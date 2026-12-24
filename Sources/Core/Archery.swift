import CoreGraphics
import Foundation

enum ShotState: String { case searching, paused, aiming, drawing, released }

struct AimTarget: Equatable { var id: Int, aim: CGPoint }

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
    /// The targets the aim may settle on. None turns the help off.
    var targets: [AimTarget] = [AimTarget(id: 0, aim: .zero)]
    /// The space bar, held down. Draws like a fist does.
    var key = false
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
    /// The target the aim has settled on.
    var target: Int?
    var locked: Bool { target != nil }
}

/// Tells fist from open hand. Between the two nothing changes, which keeps the game calm.
struct FistReader {
    private var tightest = 0.25, widest = 0.75
    private(set) var fists = 0, opens = 0, firstOpen = 0.0
    /// An open hand has been seen, so the next fist means something.
    private(set) var ready = false
    /// The last reading left no doubt.
    private(set) var clearFist = false

    mutating func read(_ r: FingerReading?, at time: Double) {
        guard let r, r.confidence >= 0.15 else { return }
        // Learn this hand's range quickly, and let it drift back slowly so one bad reading is forgotten.
        tightest = r.openness < tightest ? tightest + 0.5 * (r.openness - tightest) : min(tightest + 0.002, 0.3)
        widest = r.openness > widest ? widest + 0.5 * (r.openness - widest) : max(widest - 0.002, 0.65)
        let level = (r.openness - tightest) / (widest - tightest)
        clearFist = level < 0.15 && r.confidence >= 0.45
        if level < 0.35 { fists += 1; opens = 0 }
        else if level > 0.65 { if opens == 0 { firstOpen = time }; opens += 1; fists = 0; if opens >= 2 { ready = true } }
    }
    mutating func forget() { fists = 0; opens = 0; ready = false; clearFist = false }
}

/// Two-hand archery: one hand aims, the other makes a fist to draw and opens to shoot.
/// The hands never have to meet, stay still or stay in view: whatever was happening waits for them.
struct ArcheryInterpreter {
    private static let gracePeriod = 3.0, drawTime = 0.7, aloneAfter = 3.0, letDownAfter = 6.0

    private var output = ArcheryOutput(state: .searching)
    private var aimFilter = OneEuroFilter(minCutoff: 0.6, beta: 3), torsoFilter = OneEuroFilter(minCutoff: 0.8, beta: 4)
    private var lastPlayer: Double?, bowSeen = -100.0, stringSeen = -100.0
    private var bowReader = FistReader(), stringReader = FistReader()
    private var drawsWithBowHand = false, drawStart = 0.0, releasedAt = 0.0
    /// One reading starts the draw, a second confirms it. Without the second, opening the hand doesn't shoot.
    private var confirmed = false, letGo = false, keyWasDown = false, drawsWithKey = false

    private var centerSamples: [CGPoint] = [], centerStart: Double?, center: CGPoint?
    private var torso: CGPoint?, torsoAtCenter: CGPoint?
    private var aimsWithString = false, shift = CGPoint.zero
    private var held: CGPoint?, raw = CGPoint.zero, raws: [(time: Double, aim: CGPoint)] = []
    private var pull = 0.0, settled = CGPoint.zero, lastTime = 0.0

    mutating func update(_ input: ArcheryInput) -> ArcheryOutput {
        let time = input.time, dt = min(max(time - lastTime, 0), 0.1); lastTime = time
        output.shotPower = nil
        let keyPressed = input.key && !keyWasDown; keyWasDown = input.key
        let anyHand = input.bowHand != nil || input.stringHand != nil
        if anyHand || (input.playerVisible && output.state != .searching && output.state != .paused) { lastPlayer = time }
        guard anyHand || (lastPlayer.map { time - $0 < Self.gracePeriod } ?? false) else {
            output.state = lastPlayer == nil ? .searching : .paused
            output.draw = 0; output.ready = false; output.target = nil; endDraw()
            center = nil; centerStart = nil; centerSamples = []; held = nil; raws = []; raw = .zero; shift = .zero; pull = 0
            return output
        }
        if input.bowHand != nil { bowSeen = time }
        if input.stringHand != nil { stringSeen = time }
        if output.state == .searching || output.state == .paused { output.state = .aiming }
        if output.state == .released, time - releasedAt > 0.8 { output.state = .aiming }
        if output.state != .released, !letGo { updateAim(input, dt) }

        bowReader.read(input.bowFingers, at: time); stringReader.read(input.stringFingers, at: time)
        if output.state == .aiming {
            // With one hand missing for a while, the other does both jobs.
            output.oneHanded = time - min(stringSeen, bowSeen) > Self.aloneAfter
            let withBowHand = output.oneHanded && bowSeen > stringSeen
            // Many people hold the bow with a fist. A hand that takes over the string must open first.
            if withBowHand != drawsWithBowHand { drawsWithBowHand = withBowHand; if withBowHand { bowReader.forget() } else { stringReader.forget() } }
            let r = drawsWithBowHand ? bowReader : stringReader
            output.ready = r.ready
            if keyPressed || (r.ready && (r.fists >= 2 || r.clearFist)) { output.state = .drawing; drawStart = time; drawsWithKey = keyPressed }
        } else if output.state == .drawing, !letGo {
            let r = drawsWithBowHand ? bowReader : stringReader
            if drawsWithKey {
                if !input.key { release(at: time) }
            } else {
                if r.fists >= 2 { confirmed = true }
                if r.opens >= 2 { if confirmed { release(at: r.firstOpen - 0.12) } else { output.state = .aiming; output.draw = 0; endDraw(forget: false) } }
                // The pulling hand has been gone for long: the string is let down. Never a shot.
                else if time - (drawsWithBowHand ? bowSeen : stringSeen) > Self.letDownAfter { output.state = .aiming; output.draw = 0; endDraw() }
            }
        }
        if output.state != .released { settle(input, dt) }
        if output.state == .drawing {
            output.draw = min((time - drawStart) / Self.drawTime, 1)
            // Letting go early still gives a whole shot: the draw is finished first.
            if letGo, output.draw >= 1 { output.shotPower = 1; output.draw = 0; output.state = .released; releasedAt = time; endDraw(forget: false) }
        }
        return output
    }

    /// Letting go moves the body, so the shot keeps the aim from just before.
    private mutating func release(at time: Double) { letGo = true; raw = raws.last { $0.time <= time }?.aim ?? raw }

    private mutating func endDraw(forget: Bool = true) {
        confirmed = false; letGo = false; drawsWithKey = false
        if forget { bowReader.forget(); stringReader.forget() }
    }

    /// Camera tracking wanders by most of a target's width even when the hand is still, so nobody can aim finely
    /// with it. Pointing roughly at a target is enough: the aim settles on it, and stays until clearly moved away.
    private mutating func settle(_ input: ArcheryInput, _ dt: Double) {
        func far(_ t: AimTarget) -> Double { hypot(raw.x - t.aim.x, raw.y - t.aim.y) }
        let nearest = input.targets.min { far($0) < far($1) }, kept = input.targets.first { $0.id == output.target && far($0) < 0.95 }
        var chosen = nearest.flatMap { far($0) < 0.65 ? $0 : nil }
        // Stay with a target until another is clearly the one meant. Never change it with the bow drawn.
        if let k = kept, let n = nearest, output.state == .drawing || far(n) > 0.6 * far(k) - 0.02 { chosen = k }
        if center == nil { chosen = nil }
        output.target = chosen?.id
        if let c = chosen { settled = c.aim }
        let goal = chosen == nil ? 0 : output.state == .drawing ? 1 : 0.85
        pull += (goal - pull) * (1 - exp(-dt / 0.25))
        output.aim = CGPoint(x: raw.x + (settled.x - raw.x) * pull, y: raw.y + (settled.y - raw.y) * pull)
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
        let h = held!
        // Only with a single target: among several, the hand's place says which one is meant.
        if input.targets.count == 1, output.target == input.targets[0].id, output.state == .aiming {
            let t = input.targets[0].aim
            // While locked, the place where the hand is comfortable slowly becomes the place that means "this target".
            let k = dt / 5, wide = Self.offset(for: t.x) / input.aspect, high = Self.offset(for: t.y)
            middle.x += (h.x - wide - middle.x) * k; middle.y += (h.y - high - middle.y) * k
        }
        // Past the edge the middle comes along, so moving back works at once.
        let wide = Self.fullReach / input.aspect
        middle.x = min(max(middle.x, h.x - wide), h.x + wide); middle.y = min(max(middle.y, h.y - Self.fullReach), h.y + Self.fullReach)
        center = middle
        raw = CGPoint(x: Self.reach((h.x - middle.x) * input.aspect), y: Self.reach(h.y - middle.y))
        raws.append((time, raw)); raws.removeAll { time - $0.time > 1 }
    }

    /// This much of the picture's height moves the aim all the way. Near the middle it moves gently.
    private static let fullReach = 0.34
    private static func reach(_ v: Double) -> Double { (v < 0 ? -1 : 1) * pow(min(abs(v) / fullReach, 1), 1.5) }
    private static func offset(for aim: Double) -> Double { (aim < 0 ? -1 : 1) * pow(min(abs(aim), 1), 1 / 1.5) * fullReach }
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

