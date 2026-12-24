import AVFoundation

/// Every sound is made from scratch in code; there are no recordings.
final class Sounds {
    private let engine = AVAudioEngine(), players = (0..<6).map { _ in AVAudioPlayerNode() }, format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private var pull: AVAudioPCMBuffer!, loose: AVAudioPCMBuffer!, thunk: AVAudioPCMBuffer!, dirt: AVAudioPCMBuffer!, burst: AVAudioPCMBuffer!, forest: AVAudioPCMBuffer!, good: AVAudioPCMBuffer!, bad: AVAudioPCMBuffer!
    var on = true { didSet { engine.mainMixerNode.outputVolume = on ? 1 : 0 } }

    init() {
        for p in players { engine.attach(p); engine.connect(p, to: engine.mainMixerNode, format: format) }
        var low: Float = 0, low2: Float = 0, next = 0.0, click: Float = 0
        // Drawing: small wooden creaks that come faster as the bow bends, over a soft rub.
        pull = make(1.15) { t, noise in
            if t > next { click = 0.5 + 0.5 * abs(noise); next = t + 0.075 - 0.045 * t + 0.02 * Double(abs(noise)) }
            click *= 0.9962; low += 0.09 * (noise - low)
            let tone = sin(Float(t) * 2 * .pi * (190 + 130 * Float(t))) + 0.5 * sin(Float(t) * 2 * .pi * (437 + 210 * Float(t)))
            return (click * tone * 0.10 + low * 0.16) * min(Float(t) * 12, 1) * min(Float(1.15 - t) * 10, 1)
        }
        low = 0
        // Letting go: the string's hum, and air behind the arrow.
        loose = make(0.7) { t, noise in
            let x = Float(t), hum = sin(2 * .pi * (92 * x + 4 * (1 - exp(-x * 18)))) * exp(-x * 9) + 0.5 * sin(2 * .pi * 187 * x) * exp(-x * 13) + 0.3 * sin(2 * .pi * 391 * x) * exp(-x * 22)
            low += (0.35 * exp(-x * 5) + 0.02) * (noise - low)
            return hum * 0.55 + low * 0.55 * exp(-x * 7) * min(x * 90, 1) + noise * 0.4 * exp(-x * 180)
        }
        low = 0
        thunk = make(0.45) { t, noise in
            let x = Float(t); low += 0.16 * (noise - low)
            return sin(2 * .pi * (74 * x + 2.2 * (1 - exp(-x * 45)))) * exp(-x * 17) * 0.8 + low * exp(-x * 34) * 1.3 + sin(2 * .pi * 236 * x) * exp(-x * 28) * 0.22
        }
        dirt = make(0.3) { t, noise in low2 += 0.10 * (noise - low2); return low2 * exp(-Float(t) * 22) * 0.9 }
        burst = make(0.16) { t, noise in let x = Float(t); return noise * exp(-x * 75) * 0.9 + sin(2 * .pi * (520 - 1400 * x) * x) * exp(-x * 42) * 0.5 }
        func notes(_ list: [(Double, Float)]) -> AVAudioPCMBuffer {
            make(1.8) { t, _ in list.reduce(Float(0)) { sum, n in
                let x = Float(t - n.0); guard x > 0 else { return sum }
                return sum + (sin(2 * .pi * n.1 * x) + 0.35 * sin(4 * .pi * n.1 * x) * exp(-x * 4)) * exp(-x * 3.2) * min(x * 200, 1) * 0.22
            } }
        }
        good = notes([(0, 523.25), (0.13, 659.25), (0.26, 783.99), (0.42, 1046.5)]); bad = notes([(0, 392), (0.22, 329.63)])
        forest = evening()
        try? engine.start(); startForest()
    }
    /// Wind in the trees, crickets and a far bird. The end runs into the beginning, so it can repeat.
    private func evening() -> AVAudioPCMBuffer {
        let whole = 16.0, over = 1.0; var a: Float = 0, b: Float = 0
        let long = make(whole + over) { t, noise in
            let w = Float(t / whole) * 2 * .pi, gust = 0.55 + 0.25 * sin(w * 2) + 0.20 * sin(w * 5 + 1)
            a += (0.015 + 0.03 * gust) * (noise - a); b += 0.25 * (a - b)
            var s = b * gust * 1.5
            let beat = (t * 1.25).truncatingRemainder(dividingBy: 1), pulse = max(sin(Float(beat) * 2 * .pi * 11), 0)
            if beat < 0.45 { s += sin(Float((t * 4150).truncatingRemainder(dividingBy: 1)) * 2 * .pi) * pulse * 0.022 * (0.6 + 0.4 * sin(w * 3)) }
            for (at, f) in [(3.1, 2350), (3.42, 2650), (3.7, 2200), (10.4, 1900), (10.75, 2250)] as [(Double, Float)] {
                let x = Float(t - at); if x > 0, x < 0.22 { s += sin(2 * .pi * (f * x + 900 * x * x)) * sin(x / 0.22 * .pi) * 0.035 }
            }
            return s
        }
        let n = Int(whole * 44100), k = Int(over * 44100), out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!; out.frameLength = AVAudioFrameCount(n)
        let from = long.floatChannelData![0], to = out.floatChannelData![0]
        for i in 0..<n { let f = i < k ? Float(i) / Float(k) : 1; to[i] = from[i] * f + (i < k ? from[n + i] * (1 - f) : 0) }
        return out
    }
    private func startForest() {
        guard engine.isRunning else { return }
        players[4].stop(); players[4].volume = 0.5; players[4].scheduleBuffer(forest, at: nil, options: .loops); players[4].play()
    }
    func finish(good won: Bool) { play(5, won ? good : bad, 0.7) }
    private func make(_ seconds: Double, _ f: (Double, Float) -> Float) -> AVAudioPCMBuffer {
        let n = Int(seconds * 44100), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!; b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { b.floatChannelData![0][i] = max(-1, min(1, f(Double(i) / 44100, Float.random(in: -1...1)))) }
        return b
    }
    private func play(_ i: Int, _ b: AVAudioPCMBuffer, _ volume: Float) {
        if !engine.isRunning { try? engine.start(); startForest() }     // For example after headphones are unplugged.
        guard engine.isRunning else { return }
        players[i].stop(); players[i].volume = volume; players[i].scheduleBuffer(b); players[i].play()
    }
    func draw() { play(0, pull, 0.7) }
    func stopDraw() { players[0].stop() }
    func release(_ power: Float) { stopDraw(); play(1, loose, 0.4 + 0.5 * power) }
    func pop() { play(3, burst, 0.75) }
    func land(onTarget: Bool) { play(2, onTarget ? thunk : dirt, onTarget ? 0.85 : 0.5) }
}
