import CoreGraphics

enum ShotState: String { case searching, paused, aiming, drawing, released }

struct ArcheryInput {
    var time: Double
    /// The middle of the playing hand's palm. Nil when it can't be seen.
    var hand: CGPoint?
    /// The base of the neck. When the whole player sways, this moves too and is taken out of the aim.
    var torso: CGPoint?
    /// Set only on the frame a new finger detection arrives.
    var fingers: FingerReading?
    var aspect: CGFloat
}

struct ArcheryOutput: Equatable {
    var state: ShotState
    /// 0...1. Fills by itself while the fist is closed.
    var draw = 0.0
    /// -1...1 in both directions, y down.
    var aim = CGPoint.zero
    /// False until an open hand has been seen, so a fist raised into view can't start a shot.
    var ready = false
    /// Power of the shot, set on the one frame it is released.
    var shotPower: Double?
}

/// One-hand archery: move the hand to aim, make a fist to draw, open it to shoot.
/// Only a clear change between fist and open hand matters, so moving around never changes the state.
struct ArcheryInterpreter {
    private static let gracePeriod = 1.5, drawTime = 1.0, weakest = 0.25

    private var output = ArcheryOutput(state: .searching)
    private var aimFilter = OneEuroFilter(minCutoff: 0.8, beta: 5), torsoFilter = OneEuroFilter(minCutoff: 0.8, beta: 4)
    private var lastSeen: Double?
    private var centerSamples: [CGPoint] = [], centerStart: Double?, center: CGPoint?
    private var torso: CGPoint?, torsoAtCenter: CGPoint?
    private var held: CGPoint?, aims: [(time: Double, aim: CGPoint)] = []

    /// This player's own fist and open hand, as the camera sees them.
    private var tightest = 0.25, widest = 0.75
    private var fistReadings = 0, openReadings = 0, firstOpen = 0.0
    private var drawStart = 0.0, releasedAt = 0.0

    mutating func update(_ input: ArcheryInput) -> ArcheryOutput {
        output.shotPower = nil
        guard let hand = input.hand else {
            fistReadings = 0; openReadings = 0
            if let seen = lastSeen, input.time - seen < Self.gracePeriod { return output }
            output.state = lastSeen == nil ? .searching : .paused
            output.draw = 0; output.ready = false
            center = nil; centerStart = nil; centerSamples = []; held = nil; aims = []
            return output
        }
        lastSeen = input.time
        if output.state == .searching || output.state == .paused { output.state = .aiming }
        if output.state == .released, input.time - releasedAt > 0.8 { output.state = .aiming }
        if output.state != .released { updateAim(hand, input) }
        if let r = input.fingers, r.confidence >= 0.3 { read(r, at: input.time) }
        if output.state == .drawing { output.draw = min((input.time - drawStart) / Self.drawTime, 1) }
        return output
    }

    private mutating func read(_ r: FingerReading, at time: Double) {
        // Learn this hand's range quickly, and let it drift back slowly so one bad reading is forgotten.
        tightest = r.openness < tightest ? tightest + 0.5 * (r.openness - tightest) : min(tightest + 0.002, 0.3)
        widest = r.openness > widest ? widest + 0.5 * (r.openness - widest) : max(widest - 0.002, 0.65)
        let level = (r.openness - tightest) / (widest - tightest)
        // Between the two limits nothing changes. This is what keeps the state calm.
        if level < 0.35 { fistReadings += 1; openReadings = 0 }
        else if level > 0.65 { if openReadings == 0 { firstOpen = time }; openReadings += 1; fistReadings = 0 }
        else { return }

        switch output.state {
        case .aiming:
            if openReadings >= 2 { output.ready = true }
            if output.ready, fistReadings >= 2 { output.state = .drawing; drawStart = time; output.draw = 0 }
        case .drawing where openReadings >= 2:
            let power = min((firstOpen - drawStart) / Self.drawTime, 1)
            output.draw = 0
            guard power >= Self.weakest else { output.state = .aiming; return }
            // Opening the hand moves it, so shoot where it pointed just before.
            output.aim = aims.last { $0.time <= firstOpen - 0.12 }?.aim ?? output.aim
            output.shotPower = power; output.state = .released; releasedAt = time
        default: break
        }
    }

    private mutating func updateAim(_ hand: CGPoint, _ input: ArcheryInput) {
        if let t = input.torso { torso = torsoFilter.filter(t, at: input.time) }
        guard let center else {
            // Wherever the hand is in the first moments becomes the middle. It may move meanwhile.
            centerSamples.append(hand)
            if centerStart == nil { centerStart = input.time }
            if input.time - centerStart! > 0.6 {
                let n = Double(centerSamples.count)
                self.center = CGPoint(x: min(max(centerSamples.reduce(0) { $0 + $1.x } / n, 0.25), 0.75),
                                      y: min(max(centerSamples.reduce(0) { $0 + $1.y } / n, 0.3), 0.7))
                torsoAtCenter = torso
            }
            return
        }
        if torsoAtCenter == nil { torsoAtCenter = torso }
        var p = hand
        if let now = torso, let start = torsoAtCenter { p.x -= now.x - start.x; p.y -= now.y - start.y }
        p = aimFilter.filter(p, at: input.time)
        // The aim follows on a short leash: small tremors inside it do nothing. Longer while drawing.
        let leash = output.state == .drawing ? 0.025 : 0.012
        if let h = held {
            let d = hypot((p.x - h.x) * input.aspect, p.y - h.y)
            if d > leash { let k = (d - leash) / d; held = CGPoint(x: h.x + (p.x - h.x) * k, y: h.y + (p.y - h.y) * k) }
        } else { held = p }
        output.aim = CGPoint(x: Self.spread(held!.x, center: center.x), y: Self.spread(held!.y, center: center.y))
        aims.append((input.time, output.aim)); aims.removeAll { input.time - $0.time > 1 }
    }

    /// Uses the whole camera picture: the middle is the player's own, and the picture's edges are the limits.
    private static func spread(_ v: Double, center: Double) -> Double {
        let edge = 0.08, room = v < center ? center - edge : 1 - edge - center
        return min(max((v - center) / max(room, 0.22), -1), 1)
    }
}

/// Trackpad or mouse: point to aim, hold to draw, let go to shoot. Needs no camera.
struct PointerArchery {
    private var pressedAt: Double?, releasedAt = -10.0
    mutating func update(time: Double, aim: CGPoint, pressed: Bool) -> ArcheryOutput {
        var out = ArcheryOutput(state: .aiming, aim: aim, ready: true)
        if pressed {
            if pressedAt == nil { pressedAt = time }
            out.state = .drawing; out.draw = min(time - pressedAt!, 1)
        } else if let start = pressedAt {
            pressedAt = nil
            if time - start >= 0.25 { out.shotPower = min(time - start, 1); releasedAt = time }
        }
        if !pressed, time - releasedAt < 0.5 { out.state = .released }
        return out
    }
}

/// Gently draws the aim toward a nearby target, so shaky hands can still hit.
enum AimAssist {
    static func apply(_ aim: CGPoint, target: CGPoint, radius: Double, strength: Double = 0.8) -> CGPoint {
        let d = hypot(aim.x - target.x, aim.y - target.y)
        guard d < radius, radius > 0 else { return aim }
        let pull = strength * (1 - d / radius)
        return CGPoint(x: aim.x + (target.x - aim.x) * pull, y: aim.y + (target.y - aim.y) * pull)
    }
}
