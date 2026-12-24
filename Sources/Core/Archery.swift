import CoreGraphics
import Foundation

enum ShotState: String { case searching, paused, aiming, drawing, released }

struct ArcheryInput {
    var time: Double
    /// The hand that holds the bow, and the one that pulls the string. Nil while unseen.
    var bowHand: CGPoint?
    var stringHand: CGPoint?
    /// Set only on the frame a new finger detection arrives.
    var bowFingers: FingerReading?
    var stringFingers: FingerReading?
    /// The base of the neck. When the whole player sways, this moves too and is taken out of the aim.
    var torso: CGPoint?
    /// The player is in the picture, even when the hands can't be made out.
    var playerVisible: Bool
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
    /// Only one hand has been in view for a while, so it does everything.
    var oneHanded = false
}

/// Tells fist from open hand. Between the two nothing changes, which keeps the game calm.
struct FistReader {
    private var tightest = 0.25, widest = 0.75
    private(set) var fists = 0, opens = 0, firstOpen = 0.0
    /// An open hand has been seen, so the next fist means something.
    private(set) var ready = false

    mutating func read(_ r: FingerReading?, at time: Double) {
        guard let r, r.confidence >= 0.3 else { return }
        // Learn this hand's range quickly, and let it drift back slowly so one bad reading is forgotten.
        tightest = r.openness < tightest ? tightest + 0.5 * (r.openness - tightest) : min(tightest + 0.002, 0.3)
        widest = r.openness > widest ? widest + 0.5 * (r.openness - widest) : max(widest - 0.002, 0.65)
        let level = (r.openness - tightest) / (widest - tightest)
        if level < 0.35 { fists += 1; opens = 0 }
        else if level > 0.65 { if opens == 0 { firstOpen = time }; opens += 1; fists = 0; if opens >= 2 { ready = true } }
    }
    mutating func forget() { fists = 0; opens = 0; ready = false }
}

/// Two-hand archery: one hand aims, the other makes a fist to draw and opens to shoot.
/// The hands never have to meet, stay still or stay in view: whatever was happening waits for them.
struct ArcheryInterpreter {
    private static let gracePeriod = 3.0, drawTime = 0.9, weakest = 0.25, aloneAfter = 3.0, letDownAfter = 6.0

    private var output = ArcheryOutput(state: .searching)
    private var aimFilter = OneEuroFilter(minCutoff: 0.6, beta: 3), torsoFilter = OneEuroFilter(minCutoff: 0.8, beta: 4)
    private var lastPlayer: Double?, bowSeen = -100.0, stringSeen = -100.0
    private var bowReader = FistReader(), stringReader = FistReader()
    private var drawsWithBowHand = false, drawStart = 0.0, releasedAt = 0.0

    private var centerSamples: [CGPoint] = [], centerStart: Double?, center: CGPoint?
    private var torso: CGPoint?, torsoAtCenter: CGPoint?
    private var aimsWithString = false, shift = CGPoint.zero
    private var held: CGPoint?, aims: [(time: Double, aim: CGPoint)] = []
    private var drawAim: CGPoint?, lastTime = 0.0

    mutating func update(_ input: ArcheryInput) -> ArcheryOutput {
        let time = input.time, dt = min(max(time - lastTime, 0), 0.1); lastTime = time
        output.shotPower = nil
        let anyHand = input.bowHand != nil || input.stringHand != nil
        if anyHand || (input.playerVisible && output.state != .searching && output.state != .paused) { lastPlayer = time }
        guard anyHand || (lastPlayer.map { time - $0 < Self.gracePeriod } ?? false) else {
            output.state = lastPlayer == nil ? .searching : .paused
            output.draw = 0; output.ready = false; bowReader.forget(); stringReader.forget()
            center = nil; centerStart = nil; centerSamples = []; held = nil; aims = []; drawAim = nil; shift = .zero
            return output
        }
        if input.bowHand != nil { bowSeen = time }
        if input.stringHand != nil { stringSeen = time }
        if output.state == .searching || output.state == .paused { output.state = .aiming }
        if output.state == .released, time - releasedAt > 0.8 { output.state = .aiming; drawAim = nil }
        if output.state != .released { updateAim(input, dt) }

        bowReader.read(input.bowFingers, at: time); stringReader.read(input.stringFingers, at: time)
        if output.state == .drawing {
            shoot(drawsWithBowHand ? bowReader : stringReader, at: time)
            // The pulling hand has been gone for long: the string is let down. Never a shot.
            if output.state == .drawing, time - (drawsWithBowHand ? bowSeen : stringSeen) > Self.letDownAfter {
                output.state = .aiming; output.draw = 0; drawAim = nil; stringReader.forget(); bowReader.forget()
            }
        } else if output.state == .aiming {
            // With one hand missing for a while, the other does both jobs.
            output.oneHanded = time - min(stringSeen, bowSeen) > Self.aloneAfter
            let withBowHand = output.oneHanded && bowSeen > stringSeen
            // Many people hold the bow with a fist. A hand that takes over the string must open first.
            if withBowHand != drawsWithBowHand { drawsWithBowHand = withBowHand; if withBowHand { bowReader.forget() } else { stringReader.forget() } }
            let r = drawsWithBowHand ? bowReader : stringReader
            output.ready = r.ready
            if r.ready, r.fists >= 2 { output.state = .drawing; drawStart = time; drawAim = output.aim }
        }
        if output.state == .drawing { output.draw = min((time - drawStart) / Self.drawTime, 1) }
        return output
    }

    private mutating func shoot(_ r: FistReader, at time: Double) {
        guard r.opens >= 2 else { return }
        let power = min((r.firstOpen - drawStart) / Self.drawTime, 1)
        output.draw = 0
        guard power >= Self.weakest else { output.state = .aiming; drawAim = nil; return }
        // Letting go moves the body, so shoot where the bow pointed just before.
        output.aim = aims.last { $0.time <= r.firstOpen - 0.12 }?.aim ?? output.aim
        output.shotPower = power; output.state = .released; releasedAt = time
    }

    private mutating func updateAim(_ input: ArcheryInput, _ dt: Double) {
        let time = input.time
        if let t = input.torso { torso = torsoFilter.filter(t, at: time) }
        // The bow hand aims. The other one steps in only after the bow hand has been gone for a while.
        let useString = input.bowHand == nil && time - bowSeen > Self.aloneAfter
        guard var p = useString ? input.stringHand : input.bowHand else { return }
        if let now = torso, let start = torsoAtCenter { p.x -= now.x - start.x; p.y -= now.y - start.y }
        guard var middle = center else {
            // Wherever the hand is in the first moments becomes the middle. It may move meanwhile.
            aimsWithString = useString; centerSamples.append(p)
            if centerStart == nil { centerStart = time }
            if time - centerStart! > 0.5 {
                let n = Double(centerSamples.count)
                center = CGPoint(x: centerSamples.reduce(0) { $0 + $1.x } / n, y: centerSamples.reduce(0) { $0 + $1.y } / n)
                torsoAtCenter = torso
            }
            return
        }
        if torsoAtCenter == nil { torsoAtCenter = torso }
        // Another hand takes over without a jump: it continues from where the aim was.
        if useString != aimsWithString, let h = held { aimsWithString = useString; shift = CGPoint(x: h.x - p.x, y: h.y - p.y) }
        p.x += shift.x; p.y += shift.y
        p = aimFilter.filter(p, at: time)
        // The aim follows on a short leash: small tremors inside it do nothing. Longer while drawing.
        let leash = output.state == .drawing ? 0.03 : 0.012
        if let h = held {
            let d = hypot((p.x - h.x) * input.aspect, p.y - h.y)
            if d > leash { let k = (d - leash) / d; held = CGPoint(x: h.x + (p.x - h.x) * k, y: h.y + (p.y - h.y) * k) }
        } else { held = p }
        if output.state != .drawing {
            // The middle slowly comes to wherever the arm is comfortable.
            let k = dt / 12; middle.x += (held!.x - middle.x) * k; middle.y += (held!.y - middle.y) * k; center = middle
        }
        var aim = CGPoint(x: Self.reach((held!.x - middle.x) * input.aspect), y: Self.reach(held!.y - middle.y))
        // A drawn bow is heavy: it moves half as far, which makes the last bit of aiming easy.
        if let from = drawAim { aim = CGPoint(x: from.x + (aim.x - from.x) * 0.5, y: from.y + (aim.y - from.y) * 0.5) }
        output.aim = aim
        aims.append((time, aim)); aims.removeAll { time - $0.time > 1 }
    }

    /// A third of the picture's height moves the aim all the way. Near the middle it moves gently.
    private static func reach(_ v: Double) -> Double { let a = min(abs(v) / 0.34, 1); return (v < 0 ? -1 : 1) * pow(a, 1.5) }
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
    static func apply(_ aim: CGPoint, target: CGPoint, radius: Double, strength: Double = 0.9) -> CGPoint {
        let d = hypot(aim.x - target.x, aim.y - target.y)
        guard d < radius, radius > 0 else { return aim }
        let pull = strength * (1 - d / radius)
        return CGPoint(x: aim.x + (target.x - aim.x) * pull, y: aim.y + (target.y - aim.y) * pull)
    }
}
