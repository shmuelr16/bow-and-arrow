import CoreGraphics
import Foundation

/// How the phone is held: the browser's three orientation angles, in degrees.
struct PhoneAngles: Equatable {
    var alpha: Double, beta: Double, gamma: Double

    init(alpha: Double, beta: Double, gamma: Double) { self.alpha = alpha; self.beta = beta; self.gamma = gamma }
    /// Reads `{"a":350,"b":80,"g":-3}`. Anything odd gives nil.
    init?(json: [String: Any]) {
        func number(_ key: String) -> Double? { (json[key] as? NSNumber)?.doubleValue }
        guard let a = number("a"), let b = number("b"), let g = number("g"), abs(a) <= 360, abs(b) <= 360, abs(g) <= 360 else { return nil }
        self.init(alpha: a, beta: b, gamma: g)
    }

    /// Where the back of the phone points: degrees to the right, and degrees above the horizon. Rolling the phone
    /// turns it around this very direction, so it can't change either of them.
    var direction: (yaw: Double, pitch: Double) {
        let a = alpha * .pi / 180, b = beta * .pi / 180, g = gamma * .pi / 180
        let x = -(cos(a) * sin(g) + sin(a) * sin(b) * cos(g)), y = -(sin(a) * sin(g) - cos(a) * sin(b) * cos(g)), z = -cos(b) * cos(g)
        return (atan2(x, y) * 180 / .pi, asin(min(max(z, -1), 1)) * 180 / .pi)
    }
    /// The roll itself, counter-clockwise as the player sees it. Only the bow in the picture leans with it.
    var roll: Double {
        let b = beta * .pi / 180, g = gamma * .pi / 180
        return atan2(-cos(b) * sin(g), sin(b)) * 180 / .pi
    }
}

/// One reading from the phone. `time` is the phone's own clock in seconds.
struct PhoneSample {
    var number: Int, time: Double, angles: PhoneAngles
    /// The last round trip the phone measured, in seconds.
    var roundTrip: Double?

    init(number: Int, time: Double, angles: PhoneAngles, roundTrip: Double? = nil) {
        self.number = number; self.time = time; self.angles = angles; self.roundTrip = roundTrip
    }
    /// Reads `{"n":1,"t":123.4,"a":350,"b":80,"g":-3,"r":12}` with times in milliseconds. Anything odd gives nil.
    init?(json: [String: Any]) {
        func number(_ key: String) -> Double? { (json[key] as? NSNumber)?.doubleValue }
        guard let n = number("n"), let t = number("t"), let angles = PhoneAngles(json: json), n >= 0, n < 1e12, abs(t) < 1e13 else { return nil }
        self.init(number: Int(n), time: t / 1000, angles: angles, roundTrip: number("r").flatMap { $0 >= 0 && $0 < 60_000 ? $0 / 1000 : nil })
    }
}

/// What the game needs to know about the phone at one moment.
struct PhoneReading: Equatable {
    /// The phone is connected and its news is fresh.
    var here = false
    /// -1...1 in both directions, y down, before any help.
    var aim = CGPoint.zero
    /// Degrees from the middle, for the small phone on the screen.
    var yaw = 0.0, pitch = 0.0, roll = 0.0
    /// The phone lies almost flat, so its back points at the floor and not at the screen.
    var flat = false
    /// Half of the measured round trip, in seconds.
    var delay: Double?
}

/// Turns the way a phone is pointed into an aim.
struct PhoneAim {
    /// Without news for this long, the phone counts as lost.
    static let lostAfter = 0.5
    /// A reading that waited longer than this somewhere on the way is thrown away.
    static let oldAfter = 0.25
    /// This many degrees from the middle move the aim all the way.
    static let fullYaw = 17.5, fullPitch = 10.5

    private(set) var ignored = 0
    private var now = PhoneReading()
    private var middle: (yaw: Double, pitch: Double)?, level = 0.0, yaw: Double?, held = (yaw: 0.0, pitch: 0.0), newest = -1
    private var quickest: Double?, heard: Double?, good: Double?
    private var filter = PhoneAim.newFilter(), lean = PhoneAim.newFilter()
    /// Between shots only: the sensors' own slow turning, in degrees a second, and what is still to be moved.
    private var resting = true, drift = 0.0, owed = 0.0, lastTime: Double?, calm: (time: Double, yaw: Double)?
    private static func newFilter() -> OneEuroFilter { OneEuroFilter(minCutoff: 1.5, beta: 15) }

    /// `start` is how the phone was held when the player tapped Start. That is the middle.
    init(start: PhoneAngles? = nil) { if let start, !Self.isFlat(start) { place(start) } }
    private mutating func place(_ a: PhoneAngles) { let d = a.direction; middle = d; yaw = d.yaw; held = d; level = a.roll }
    private static func isFlat(_ a: PhoneAngles) -> Bool { abs(a.direction.pitch) > 65 }

    /// Returns false when the reading was out of order or old.
    @discardableResult
    mutating func update(_ s: PhoneSample, arrived: Double) -> Bool {
        guard s.number > newest else { ignored += 1; return false }
        newest = s.number
        // The two clocks differ by an unknown amount. The quickest reading so far shows it, and any extra is waiting.
        // The slow rise forgives clocks that drift and a network that became slower for good.
        let gap = arrived - s.time
        quickest = min(gap, quickest.map { $0 + max(arrived - (heard ?? arrived), 0) * 0.02 } ?? gap)
        heard = arrived
        if let r = s.roundTrip { now.delay = now.delay.map { $0 + (r / 2 - $0) * 0.1 } ?? r / 2 }
        guard gap - quickest! <= Self.oldAfter else { ignored += 1; return false }
        good = arrived

        now.flat = Self.isFlat(s.angles)
        guard !now.flat else { return true }     // The last aim is kept.
        if middle == nil { place(s.angles) }
        let d = s.angles.direction, dt = min(max(s.time - (lastTime ?? s.time), 0), 0.1); lastTime = s.time
        // Counted on past north, so the aim never jumps there.
        let turned = Self.wrap(d.yaw - yaw!); yaw! += turned
        let p = filter.filter(CGPoint(x: yaw! * .pi / 180, y: d.pitch * .pi / 180), at: s.time)
        held = (Double(p.x) * 180 / .pi, Double(p.y) * 180 / .pi)
        now.roll = Double(lean.filter(CGPoint(x: Self.wrap(s.angles.roll - level) * .pi / 180, y: 0), at: s.time).x) * 180 / .pi

        // A hand sways back and forth, but the sensors creep one way. Only what remains over a long calm time counts.
        if resting, dt > 0 {
            if calm == nil { calm = (s.time, held.yaw) }
            if let c = calm, s.time - c.time >= 1 {
                let speed = (held.yaw - c.yaw) / (s.time - c.time)
                if abs(speed) < 0.5 { drift = min(max(drift + (speed - drift) / 12, -0.1), 0.1) }
                calm = (s.time, held.yaw)
            }
            let step = min(max(owed, -0.6 * dt), 0.6 * dt); owed -= step
            middle!.yaw += step
        } else { calm = nil }
        middle!.yaw += drift * dt
        // Past the edge the middle comes along, so moving back works at once.
        middle!.yaw = min(max(middle!.yaw, held.yaw - Self.fullYaw), held.yaw + Self.fullYaw)
        middle!.pitch = min(max(middle!.pitch, held.pitch - Self.fullPitch), held.pitch + Self.fullPitch)
        show()
        return true
    }
    private mutating func show() {
        guard let m = middle else { return }
        now.yaw = held.yaw - m.yaw; now.pitch = held.pitch - m.pitch
        now.aim = CGPoint(x: now.yaw / Self.fullYaw, y: -now.pitch / Self.fullPitch)
    }

    /// Makes the present position the middle.
    mutating func recenter() {
        guard middle != nil else { return }
        middle = held; level += now.roll; lean = Self.newFilter(); now.roll = 0; owed = 0; show()
    }
    /// Between shots, `offset` says how far the aim is beside the target it is meant for. The middle slowly moves by
    /// that much, so a sensor that wandered off is put right. While the bow is drawn nothing moves.
    mutating func rest(_ on: Bool, offset: Double = 0) { resting = on; owed = on ? offset * Self.fullYaw : 0 }
    /// The connection is gone. No need to wait for the silence.
    mutating func lose() { good = nil }

    func reading(at time: Double) -> PhoneReading {
        var r = now; r.here = middle != nil && (good.map { time - $0 < Self.lostAfter } ?? false)
        return r
    }

    private static func wrap(_ a: Double) -> Double { let r = (a + 180).truncatingRemainder(dividingBy: 360); return (r < 0 ? r + 360 : r) - 180 }
}

/// Draws the aim onto a target once it is close. A phone aims finely, so everywhere else it moves freely.
struct AimMagnet {
    static let range = 0.24
    private(set) var target: Int?

    mutating func pull(_ p: CGPoint, targets: [AimTarget]) -> CGPoint {
        // The picture is wider than high, and so is the aim.
        func far(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, (a.y - b.y) * Double(Sight.pitch / Sight.yaw)) }
        guard let near = targets.min(by: { far(p, $0.aim) < far(p, $1.aim) }) else { target = nil; return p }
        // Two close targets share the space between them.
        let others = targets.filter { $0.id != near.id }.map { far(near.aim, $0.aim) / 2 }.min() ?? Self.range
        let reach = min(Self.range, others), u = reach > 0.001 ? far(p, near.aim) / reach : 1
        // Only where the shot really hits even a balloon. Keeping a target is a little easier than getting one.
        if near.id != target || u > 0.55 { target = u < 0.45 ? near.id : nil }
        guard u < 1 else { return p }
        let k = u * u * (3 - 2 * u)
        return CGPoint(x: near.aim.x + (p.x - near.aim.x) * k, y: near.aim.y + (p.y - near.aim.y) * k)
    }
}

/// The phone aims. For now the space bar on the Mac draws and shoots; the string on the phone comes next.
struct PhoneArchery {
    private static let drawTime = 0.7, shortest = 0.2
    private var magnet = AimMagnet(), drawStart: Double?, keyWasDown = false, releasedAt = -10.0, aim = CGPoint.zero, seen = false
    /// How far the raw aim is beside its target. Zero without one.
    private(set) var offset = 0.0
    private(set) var drawing = false

    mutating func update(time: Double, phone: PhoneReading, targets: [AimTarget], key: Bool) -> ArcheryOutput {
        let pressed = key && !keyWasDown; keyWasDown = key
        guard phone.here else {
            // A lost phone lets the string down. The key must be pressed again before anything can be shot.
            drawStart = nil; drawing = false; offset = 0
            return ArcheryOutput(state: seen ? .paused : .searching, aim: aim)
        }
        seen = true
        aim = magnet.pull(phone.aim, targets: targets)
        offset = targets.first { $0.id == magnet.target }.map { phone.aim.x - $0.aim.x } ?? 0
        var out = ArcheryOutput(state: .aiming, aim: aim, ready: true, target: magnet.target)
        if pressed { drawStart = time }
        if let start = drawStart {
            if key { out.state = .drawing; out.draw = min((time - start) / Self.drawTime, 1) } else {
                drawStart = nil
                if time - start >= Self.shortest { out.shotPower = 1; releasedAt = time }
            }
        }
        drawing = drawStart != nil
        if !drawing, time - releasedAt < 0.5 { out.state = .released }
        return out
    }
}

/// Lets in one phone, and only with the code.
struct PhoneGate {
    enum Verdict: Equatable { case welcome, wrongCode, busy }
    static let tries = 5
    private(set) var code = PhoneGate.newCode()
    private(set) var archer: Int?
    private var wrong = 0

    mutating func knock(_ id: Int, code given: String) -> Verdict {
        guard given == code else {
            wrong += 1
            // Four digits are quickly guessed, so guessing changes them.
            if wrong >= Self.tries { wrong = 0; let old = code; while code == old { code = Self.newCode() } }
            return .wrongCode
        }
        guard archer == nil || archer == id else { return .busy }
        archer = id; wrong = 0
        return .welcome
    }
    mutating func left(_ id: Int) { if archer == id { archer = nil } }
    private static func newCode() -> String { String(format: "%04d", Int.random(in: 0...9999)) }
}
