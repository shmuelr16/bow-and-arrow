import CoreGraphics
import Foundation
import simd

/// What one of the player's hands is doing, ready to be shown by a hand in the game. The mirrored picture and the
/// view in the game agree: right is right, up is up, and toward the camera is away from the player (-Z).
struct HandMotion: Equatable {
    /// How far the hand has moved from where it was first held up, in metres.
    var place = V3.zero
    /// Where the fingers point, and where the back of the hand faces.
    var forward = V3(0, 0.5, -0.86), back = V3(0, 0.86, 0.5)
    /// Lean of the line of knuckles since the start, counter-clockwise, in radians.
    var lean: Float = 0
    /// Bend of each finger from the thumb on: 0 is straight, 1 is folded into a fist.
    var curl: [Float] = Array(repeating: 0.3, count: 5)
}

/// Turns the joints of one tracked hand into motion. A still hand gives perfectly still motion.
struct HandMimic {
    /// About how many metres the height of the picture covers where the hands are.
    static let metres: Float = 0.6, reach = V3(0.20, 0.16, 0)
    private static let across = distance(HandRig.points[1][0], HandRig.points[4][0]), along = length(HandRig.points[2][0])
    private static let slant = dot(normalize(HandRig.points[4][0] - HandRig.points[1][0]), normalize(HandRig.points[2][0]))

    private(set) var motion: HandMotion?
    private var home: CGPoint?, samples: [CGPoint] = [], started = 0.0, filter = OneEuroFilter(minCutoff: 1.1, beta: 5)
    private var held: CGPoint?, seen = -10.0, last = 0.0, startLean: Float?, turned = false

    mutating func update(pose: HandPose?, palm: CGPoint?, side: Side, aspect: CGFloat, time: Double) -> HandMotion? {
        let dt = Float(min(max(time - last, 0), 0.1)); last = time
        guard let palm else {
            // A hand that was lost waits in its place for a moment.
            // Its place and home are remembered, so it comes back where it really is.
            if time - seen > 1 { turned = false; return nil }
            return motion
        }
        seen = time
        var m = motion ?? HandMotion()
        let p = filter.filter(CGPoint(x: palm.x * aspect, y: 1 - palm.y), at: time)
        if let h = held {
            // Small tremors of the detection inside this distance do nothing.
            let d = hypot(p.x - h.x, p.y - h.y), leash = 0.008
            if d > leash { let k = (d - leash) / d; held = CGPoint(x: h.x + (p.x - h.x) * k, y: h.y + (p.y - h.y) * k) }
        } else { held = p; started = time }
        if home == nil || time - started < 0.4 {
            samples.append(p); let n = CGFloat(samples.count)
            home = CGPoint(x: samples.reduce(0) { $0 + $1.x } / n, y: samples.reduce(0) { $0 + $1.y } / n)
        }
        // Past the edge home comes along, so moving back works at once.
        let w = CGFloat(Self.reach.x / Self.metres), h = CGFloat(Self.reach.y / Self.metres)
        home!.x = min(max(home!.x, held!.x - w), held!.x + w); home!.y = min(max(home!.y, held!.y - h), held!.y + h)
        // Nobody moves a hand faster than this in front of a computer: it's the detection changing its mind.
        let goal = V3(Float(held!.x - home!.x), Float(held!.y - home!.y), 0) * Self.metres, way = goal - m.place, most = 1.6 * max(dt, 1 / 60)
        m.place = length(way) > most && motion != nil ? m.place + way / length(way) * most : goal
        if let pose { turn(&m, pose, side, Float(aspect), dt); bend(&m, pose, aspect, dt) }
        motion = m; return m
    }

    // MARK: Turning

    /// The direction of the hand in space, from where the wrist and three knuckles are in the flat picture.
    /// Their real distances are known, so how much they look shortened tells the depth. That leaves two
    /// answers, one the reflection of the other.
    static func directions(wrist: SIMD2<Float>, index: SIMD2<Float>, middle: SIMD2<Float>, little: SIMD2<Float>) -> [(forward: V3, across: V3)] {
        let f = middle - wrist, a = little - index, F = along, A = across, c = slant * F * A
        let ff = dot(f, f), aa = dot(a, a), fa = dot(f, a)
        // With s² the scale: (s²F² - ff)(s²A² - aa) = (s²c - fa)²
        let qa = F * F * A * A - c * c, qb = -(F * F * aa + A * A * ff - 2 * c * fa), qc = ff * aa - fa * fa
        let s2 = (-qb + max(qb * qb - 4 * qa * qc, 0).squareRoot()) / (2 * qa)
        guard s2 > 1e-6 else { return [] }
        let zf = max(s2 * F * F - ff, 0).squareRoot(), za = max(s2 * A * A - aa, 0).squareRoot() * (s2 * c - fa < 0 ? -1 : 1)
        return [-1, 1].map { (normalize(V3(f.x, f.y, zf * $0)), normalize(V3(a.x, a.y, za * $0))) }
    }

    private mutating func turn(_ m: inout HandMotion, _ pose: HandPose, _ side: Side, _ aspect: Float, _ dt: Float) {
        func at(_ j: HandJoint) -> SIMD2<Float>? { pose.joints[j].flatMap { $0.confidence >= 0.25 ? SIMD2(Float($0.position.x) * aspect, 1 - Float($0.position.y)) : nil } }
        guard let w = at(.wrist), let i = at(.indexMCP), let k = at(.middleMCP), let l = at(.littleMCP), distance(w, k) + distance(i, l) > 0.03 else { return }
        let options = Self.directions(wrist: w, index: i, middle: k, little: l).map { o -> (V3, V3) in
            let b = cross(o.across, o.forward) * (side == .right ? 1 : -1)
            return (o.forward, length(b) > 0.01 ? normalize(b) : m.back)
        }
        // Of the two answers, the one nearer to how the hand was. Reaching toward the camera is more likely than away.
        func cost(_ o: (V3, V3)) -> Float { (turned ? distance(o.0, m.forward) + distance(o.1, m.back) : 0) + 0.5 * max(o.0.z, 0) }
        guard let best = options.min(by: { cost($0) < cost($1) }) else { return }
        let off = max(distance(best.0, m.forward), distance(best.1, m.back))
        // Calm for small differences, quick for real turns.
        let t = turned ? (off < 0.10 ? 0 : 1 - exp(-dt * (2 + 9 * min(off, 1)))) : 1
        m.forward = normalize(m.forward + (best.0 - m.forward) * t); let b = m.back + (best.1 - m.back) * t, flat = b - m.forward * dot(b, m.forward)
        if length(flat) > 0.05 { m.back = normalize(flat) }
        turned = true
        let line = i - l
        if length(line) > 0.35 * distance(w, k) {
            let angle = atan2(line.y, line.x); if startLean == nil { startLean = angle }
            var d = angle - startLean!; if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
            // A half turn means the hand was flipped over, not that the bow is upside down.
            d = abs(d) > 1.2 ? 0 : min(max(d, -0.45), 0.45)
            if abs(d - m.lean) > 0.09 { m.lean += (d - m.lean) * (1 - exp(-dt * 4)) }
        }
    }

    // MARK: Fingers

    /// How far each finger is folded, or nil where the joints can't be seen.
    static func curls(_ pose: HandPose, aspect: CGFloat) -> [Float?] {
        func at(_ j: HandJoint) -> CGPoint? { pose.joints[j].flatMap { $0.confidence >= 0.15 ? $0.position : nil } }
        var out: [Float?] = Array(repeating: nil, count: 5)
        if let t = at(.thumbTip), let i = at(.indexMCP), let l = at(.littleMCP), let w = at(.wrist), let k = at(.middleMCP) {
            let size = max(i.distance(to: l, aspect: aspect), 0.6 * w.distance(to: k, aspect: aspect))
            if size > 0.01 { out[0] = 1 - Float(min(max((t.distance(to: l, aspect: aspect) / size - 0.9) / 0.8, 0), 1)) }
        }
        guard let w = at(.wrist) else { return out }
        for (f, base) in [HandJoint.indexMCP, .middleMCP, .ringMCP, .littleMCP].enumerated() {
            guard let mid = at(HandJoint(rawValue: base.rawValue + 1)!), let tip = at(HandJoint(rawValue: base.rawValue + 3)!) else { continue }
            let r = w.distance(to: mid, aspect: aspect); guard r > 0.01 else { continue }
            out[f + 1] = 1 - Float(min(max((w.distance(to: tip, aspect: aspect) / r - 0.82) / 0.42, 0), 1))
        }
        return out
    }
    private func bend(_ m: inout HandMotion, _ pose: HandPose, _ aspect: CGFloat, _ dt: Float) {
        for (f, c) in Self.curls(pose, aspect: aspect).enumerated() { if let c, abs(c - m.curl[f]) > 0.06 { m.curl[f] += (c - m.curl[f]) * (1 - exp(-dt * 11)) } }
    }

    // MARK: Showing

    /// The game's hand with the same bend in every finger.
    static func shape(_ curl: [Float]) -> HandShape {
        var open = HandShape(), fist = HandShape()
        open.flex = [V3(0, 0.05, 0.05), V3(0.05, 0.10, 0.06), V3(0.04, 0.10, 0.06), V3(0.05, 0.11, 0.07), V3(0.07, 0.13, 0.08)]; open.spread = [-0.15, -0.10, 0, 0.09, 0.20]
        fist.flex = [V3(0.45, 0.55, 0.55), V3(1.40, 1.70, 0.85), V3(1.45, 1.72, 0.85), V3(1.45, 1.70, 0.85), V3(1.42, 1.62, 0.80)]; fist.spread[0] = 0.30; fist.thumbRoll = 0.45
        return HandShape.mix(open, fist, fingers: curl, wrist: 0)
    }
    /// Turns a right hand so its fingers point along `forward` with its back toward `back`.
    static func rotation(forward f: V3, back b: V3) -> simd_quatf {
        let z = -normalize(f), y = normalize(b - z * dot(b, z)); return simd_quatf(simd_float3x3(cross(y, z), y, z))
    }
    /// Bends the wrist so the forearm comes from the elbow.
    static func wrist(_ turn: simd_quatf, toElbow d: V3) -> SIMD2<Float> {
        let l = turn.inverse.act(normalize(d)); return SIMD2(min(max(atan2(-l.y, max(l.z, 0.05)), -1.1), 1.1), min(max(asin(min(max(l.x, -1), 1)), -0.5), 0.5))
    }
}
