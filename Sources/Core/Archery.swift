import CoreGraphics

/// Measured once per player. Distances are in units of frame height.
struct Calibration: Codable, Equatable {
    var isRightHanded = true
    var restDistance = 0.12
    var fullDistance = 0.45
    var aimCenterX = 0.5
    var aimCenterY = 0.45

    var bowSide: Side { isRightHanded ? .left : .right }
    var stringSide: Side { bowSide.other }
}

enum ShotState: String { case searching, paused, aiming, drawing, released }

struct ArcheryInput {
    var time: Double
    /// Nil when the hand can't be seen.
    var bowHand: CGPoint?
    var stringHand: CGPoint?
    /// Set only on the frame a new finger detection arrives.
    var fingers: FingerReading?
    /// False as soon as one Vision result comes back without the player.
    var bodyVisible: Bool
    var aspect: CGFloat
    /// The hand position now comes from a different detector, so a jump in it is not a real movement.
    var sourceChanged = false
}

struct ArcheryOutput: Equatable {
    var state: ShotState
    /// 0...1
    var draw = 0.0
    /// -1...1 in both directions, y down. (0, 0) is the calibrated centre.
    var aim = CGPoint.zero
    /// Power of the shot, set on the one frame it is released.
    var shotPower: Double?
}

/// Turns hand positions into aiming, drawing and releasing.
struct ArcheryInterpreter {
    var calibration: Calibration { didSet { reset() } }
    private(set) var state: ShotState = .searching

    /// Heavier smoothing for the aim only, so a hand that trembles still aims steadily.
    private var aimFilter = OneEuroFilter(minCutoff: 0.7, beta: 5), aims: [(time: Double, aim: CGPoint)] = []
    private var bowFilter = OneEuroFilter(), stringFilter = OneEuroFilter(minCutoff: 3, beta: 20)
    private var lastSeen: Double?
    private var output = ArcheryOutput(state: .searching)
    private var history: [(time: Double, reach: Double)] = []
    private var settledSince: Double?, settledReach: Double?
    private var tightestGrip: Double?, openReadings = 0
    private var releasedAt = 0.0, needsRearm = false, lastReach = 0.0

    init(calibration: Calibration) { self.calibration = calibration }

    mutating func reset() { let c = calibration; self = ArcheryInterpreter(quiet: c) }
    private init(quiet c: Calibration) { calibration = c }

    private mutating func endDraw() {
        history = []; settledSince = nil; settledReach = nil; tightestGrip = nil; openReadings = 0
    }

    mutating func update(_ input: ArcheryInput) -> ArcheryOutput {
        output.shotPower = nil
        guard input.bodyVisible, let bowRaw = input.bowHand, let stringRaw = input.stringHand else {
            // Ride out a short gap without moving or firing, then pause.
            if let seen = lastSeen, input.time - seen < 0.6 { openReadings = 0; settledSince = nil; settledReach = nil; return output }
            state = lastSeen == nil ? .searching : .paused
            // Hands held close can hide each other. That gap alone doesn't need a new start.
            endDraw(); if lastReach > 0.35 { needsRearm = true }
            output.state = state; output.draw = 0
            return output
        }
        lastSeen = input.time
        let bow = bowFilter.filter(bowRaw, at: input.time), string = stringFilter.filter(stringRaw, at: input.time)
        let span = max(calibration.fullDistance - calibration.restDistance, 0.05)
        /// 0 at rest, 1 at full draw, and beyond 1 when pulled further.
        let reach = (Double(bow.distance(to: string, aspect: input.aspect)) - calibration.restDistance) / span
        lastReach = reach
        if input.sourceChanged { history = []; settledSince = nil; settledReach = nil }
        let steady = aimFilter.filter(bowRaw, at: input.time)
        output.aim = CGPoint(x: Self.spread(steady.x, center: calibration.aimCenterX), y: Self.spread(steady.y, center: calibration.aimCenterY))
        aims.append((input.time, output.aim)); aims.removeAll { input.time - $0.time > 0.3 }
        if state == .searching || state == .paused { state = .aiming }
        if state == .released, input.time - releasedAt > 0.7 { state = .aiming }
        if needsRearm, reach < 0.2 { needsRearm = false }

        if state == .aiming, !needsRearm, reach > 0.2 { endDraw(); state = .drawing }
        if state == .drawing {
            history.append((input.time, reach))
            history.removeAll { input.time - $0.time > 0.3 }
            if reach < 0.1 {
                state = .aiming; endDraw()          // Let down gently: no shot.
            } else if fingersOpened(input.fingers) || pulledSharply(at: input.time, reach: reach) {
                // The hand moves while letting go, so use the draw from just before.
                let before = history.filter { input.time - $0.time > 0.08 }.map(\.reach)
                output.shotPower = min(max(settledReach ?? before.max() ?? reach, 0), 1)
                // Letting go shakes the bow hand too, so shoot where it pointed a moment earlier.
                output.aim = aims.last { input.time - $0.time >= 0.12 }?.aim ?? output.aim
                state = .released; releasedAt = input.time; needsRearm = true
                endDraw()
            }
        }
        output.draw = state == .drawing ? min(max(reach, 0), 1) : 0
        output.state = state
        return output
    }

    /// Uses the whole camera picture: the comfortable spot is the middle, and the picture's edges are the limits.
    private static func spread(_ v: Double, center: Double) -> Double {
        let edge = 0.06, room = v < center ? center - edge : 1 - edge - center
        return min(max((v - center) / max(room, 0.22), -1), 1)
    }

    private mutating func fingersOpened(_ reading: FingerReading?) -> Bool {
        guard let r = reading, r.confidence >= 0.4 else { return false }
        // Judged against this hand's own tightest grip: seen from the front, a closed hand can look half open.
        let grip = min(tightestGrip ?? r.openness, r.openness)
        tightestGrip = grip
        guard r.openness > 0.5, r.openness > grip + 0.3 else { openReadings = 0; return false }
        openReadings += 1
        // One very clear reading is enough; otherwise wait for a second.
        return openReadings >= 2 || (r.confidence > 0.6 && r.openness > 0.8)
    }

    /// A sharp pull counts only after the string was held still, so drawing quickly never fires.
    private mutating func pulledSharply(at time: Double, reach: Double) -> Bool {
        guard let old = history.last(where: { time - $0.time >= 0.09 }) else { return false }
        let speed = (reach - old.reach) / (time - old.time)
        if let settled = settledReach, speed > 1.6, reach > settled + 0.14 { return true }
        if abs(speed) < 0.5, reach > 0.35 {
            if settledSince == nil { settledSince = time }
            if time - settledSince! > 0.15 { settledReach = reach }
        } else if speed < -0.5 || settledReach == nil || reach > (settledReach ?? 0) + 0.5 {
            settledSince = nil; settledReach = nil
        }
        return false
    }
}

enum CalibrationStep: Int { case showHands, handsClose, fullDraw, done }

/// Walks the player through three poses, using only the two hands. Each is accepted after being held still.
struct CalibrationSession {
    private(set) var step: CalibrationStep = .showHands
    private(set) var progress = 0.0
    private(set) var result: Calibration
    private var apart = 0.0
    private var samples: [(time: Double, bow: CGPoint, distance: Double)] = []
    static let holdTime = 0.4

    init(isRightHanded: Bool) { result = Calibration(isRightHanded: isRightHanded) }

    mutating func update(time: Double, bowHand: CGPoint?, stringHand: CGPoint?, aspect: CGFloat) {
        guard step != .done else { return }
        guard let bow = bowHand, let string = stringHand else { samples = []; progress = 0; return }
        let d = Double(bow.distance(to: string, aspect: aspect))
        let poseOK: Bool
        switch step {
        case .showHands: poseOK = d > 0.25
        case .handsClose: poseOK = d < apart * 0.7
        case .fullDraw: poseOK = d > result.restDistance + 0.12
        case .done: poseOK = false
        }
        samples.append((time, bow, d))
        samples.removeAll { time - $0.time > Self.holdTime + 0.1 }
        let ds = samples.map(\.distance)
        guard poseOK, ds.max()! - ds.min()! < 0.16 else { samples = Array(samples.suffix(1)); progress = 0; return }
        progress = min((time - samples[0].time) / Self.holdTime, 1)
        guard progress >= 1 else { return }
        let mid = samples.count / 2, distance = ds.sorted()[mid]
        switch step {
        case .showHands: apart = distance; step = .handsClose
        case .handsClose: result.restDistance = distance; step = .fullDraw
        case .fullDraw:
            result.fullDistance = distance
            result.aimCenterX = Double(samples.map(\.bow.x).sorted()[mid])
            result.aimCenterY = Double(samples.map(\.bow.y).sorted()[mid])
            step = .done
        case .done: break
        }
        samples = []; progress = 0
    }
}
