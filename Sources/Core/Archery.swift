import CoreGraphics

enum ShotState: String { case searching, paused, aiming, drawing, released }

struct ArcheryInput {
    var time: Double
    /// Nil when that hand can't be seen.
    var bowHand: CGPoint?
    var stringHand: CGPoint?
    /// Wrist to knuckles, in units of frame height. Tells how close the player sits.
    var handSize: Double?
    /// The base of the neck. When the whole player sways, this moves too and is taken out of the aim.
    var torso: CGPoint?
    /// Set only on the frame a new finger detection arrives.
    var fingers: FingerReading?
    /// False when Vision doesn't see the player at all.
    var playerVisible: Bool
    var aspect: CGFloat
}

struct ArcheryOutput: Equatable {
    var state: ShotState
    /// 0...1. While drawing it only goes up, so a wavering hand keeps its power.
    var draw = 0.0
    /// -1...1 in both directions, y down.
    var aim = CGPoint.zero
    /// Power of the shot, set on the one frame it is released.
    var shotPower: Double?
}

/// Turns hand positions into aiming, drawing and releasing. Built for someone who sits at a laptop
/// and never holds still: there is nothing to calibrate, and one lost hand doesn't spoil a shot.
struct ArcheryInterpreter {
    private static let gracePeriod = 1.5

    private var output = ArcheryOutput(state: .searching)
    private var bowFilter = OneEuroFilter(minCutoff: 1.5, beta: 12), stringFilter = OneEuroFilter(minCutoff: 1.5, beta: 12)
    private var aimFilter = OneEuroFilter(minCutoff: 0.8, beta: 5), torsoFilter = OneEuroFilter(minCutoff: 0.8, beta: 4)
    private var lastSeen: Double?, handSize: Double?

    private var centerSamples: [CGPoint] = [], centerStart: Double?, center: CGPoint?
    private var torso: CGPoint?, torsoAtCenter: CGPoint?
    private var held: CGPoint?, aims: [(time: Double, aim: CGPoint)] = []

    private var reaches: [(time: Double, reach: Double)] = []
    private var closeSince: Double?, calmReach: Double?
    private var tightestGrip: Double?, openReadings = 0, lastFingers = -10.0
    private var releasedAt = 0.0, needsRearm = false

    private mutating func endDraw() {
        reaches = []; closeSince = nil; calmReach = nil; tightestGrip = nil; openReadings = 0; output.draw = 0
    }

    mutating func update(_ input: ArcheryInput) -> ArcheryOutput {
        output.shotPower = nil
        guard input.playerVisible, input.bowHand != nil || input.stringHand != nil else {
            openReadings = 0; calmReach = nil
            if let seen = lastSeen, input.time - seen < Self.gracePeriod { return output }
            if output.state == .drawing { needsRearm = true }
            output.state = lastSeen == nil ? .searching : .paused
            endDraw(); center = nil; centerStart = nil; centerSamples = []; held = nil
            return output
        }
        lastSeen = input.time
        if output.state == .searching || output.state == .paused { output.state = .aiming }
        if output.state == .released, input.time - releasedAt > 0.7 { output.state = .aiming }
        if let bow = input.bowHand { updateAim(bow, input) }
        // With one hand missing, the draw simply stays as it was.
        if let bow = input.bowHand, let string = input.stringHand { updateDraw(bow, string, input) }
        return output
    }

    // MARK: Aim

    private mutating func updateAim(_ bow: CGPoint, _ input: ArcheryInput) {
        if let t = input.torso { torso = torsoFilter.filter(t, at: input.time) }
        guard let center else {
            // Wherever the hand is in the first moments becomes the middle. It may move meanwhile.
            centerSamples.append(bow)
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
        var p = bow
        if let now = torso, let start = torsoAtCenter { p.x -= now.x - start.x; p.y -= now.y - start.y }
        p = aimFilter.filter(p, at: input.time)
        // The aim follows on a short leash: small tremors inside it do nothing. Longer while drawing.
        let leash = output.state == .drawing ? 0.02 : 0.01
        if let h = held {
            let dx = (p.x - h.x) * input.aspect, dy = p.y - h.y, d = hypot(dx, dy)
            if d > leash { let k = (d - leash) / d; held = CGPoint(x: h.x + (p.x - h.x) * k, y: h.y + (p.y - h.y) * k) }
        } else { held = p }
        output.aim = CGPoint(x: Self.spread(held!.x, center: center.x), y: Self.spread(held!.y, center: center.y))
        aims.append((input.time, output.aim)); aims.removeAll { input.time - $0.time > 0.4 }
    }

    /// Uses the whole camera picture: the middle is the player's own, and the picture's edges are the limits.
    private static func spread(_ v: Double, center: Double) -> Double {
        let edge = 0.08, room = v < center ? center - edge : 1 - edge - center
        return min(max((v - center) / max(room, 0.22), -1), 1)
    }

    // MARK: Draw and release

    private mutating func updateDraw(_ bowRaw: CGPoint, _ stringRaw: CGPoint, _ input: ArcheryInput) {
        // The scale follows how close the player sits, but stays fixed during a draw.
        if let size = input.handSize, output.state != .drawing { handSize = handSize.map { $0 + 0.05 * (size - $0) } ?? size }
        let size = min(max(handSize ?? 0.14, 0.05), 0.22), rest = 1.6 * size, span = 1.8 * size
        let bow = bowFilter.filter(bowRaw, at: input.time), string = stringFilter.filter(stringRaw, at: input.time)
        /// 0 with the hands near each other, 1 at full draw, more when pulled further.
        let reach = (Double(bow.distance(to: string, aspect: input.aspect)) - rest) / span

        if needsRearm, reach < 0.35 { needsRearm = false }
        if output.state == .aiming, !needsRearm, reach > 0.25 { endDraw(); output.state = .drawing }
        guard output.state == .drawing else { return }

        reaches.append((input.time, reach)); reaches.removeAll { input.time - $0.time > 0.4 }
        output.draw = max(output.draw, min(max(reach, 0), 1))
        if reach < 0.1 {
            if closeSince == nil { closeSince = input.time }
            // Hands brought back together on purpose: no shot.
            if input.time - closeSince! > 0.25 { endDraw(); output.state = .aiming }
            return
        }
        closeSince = nil
        guard fingersOpened(input) || pulledSharply(input.time, reach) else { return }
        output.shotPower = output.draw
        // Letting go shakes the bow hand too, so shoot where it pointed a moment earlier.
        output.aim = aims.last { input.time - $0.time >= 0.15 }?.aim ?? output.aim
        output.state = .released; releasedAt = input.time; needsRearm = true
        endDraw()
    }

    private mutating func fingersOpened(_ input: ArcheryInput) -> Bool {
        guard let r = input.fingers, r.confidence >= 0.35 else { return false }
        lastFingers = input.time
        // Judged against this hand's own tightest grip: seen from the front, a closed hand can look half open.
        let grip = min(tightestGrip ?? r.openness, r.openness)
        tightestGrip = grip
        guard r.openness > 0.5, r.openness > grip + 0.3 else { openReadings = 0; return false }
        openReadings += 1
        // One very clear reading is enough; otherwise wait for a second.
        return openReadings >= 2 || (r.confidence > 0.6 && r.openness > 0.8)
    }

    /// The backup for when the fingers can't be read. It takes a real jerk, so ordinary moving never fires.
    private mutating func pulledSharply(_ time: Double, _ reach: Double) -> Bool {
        guard let old = reaches.last(where: { time - $0.time >= 0.1 }) else { return false }
        let speed = (reach - old.reach) / (time - old.time)
        if let calm = calmReach, time - lastFingers > 1, speed > 2.4, reach > calm + 0.35 { return true }
        if abs(speed) < 0.8, time - reaches[0].time > 0.3 { calmReach = reach }
        return false
    }
}

/// Gently draws the aim toward a nearby target, so shaky hands can still hit.
enum AimAssist {
    static func apply(_ aim: CGPoint, target: CGPoint, radius: Double, strength: Double = 0.6) -> CGPoint {
        let d = hypot(aim.x - target.x, aim.y - target.y)
        guard d < radius, radius > 0 else { return aim }
        let pull = strength * (1 - d / radius)
        return CGPoint(x: aim.x + (target.x - aim.x) * pull, y: aim.y + (target.y - aim.y) * pull)
    }
}
