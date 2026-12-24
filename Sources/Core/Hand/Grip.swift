import Foundation
import simd

/// Closes the hand around a round pole until the skin touches it.
/// The pole runs along the hand's own X axis, from the thumb side to the little finger.
struct Grip {
    var shape: HandShape
    /// A point on the pole's axis, in the hand's own space.
    var center: V3

    /// The three bones of a finger after bending.
    static func chain(_ f: Int, _ s: HandShape) -> [simd_float4x4] {
        var out: [simd_float4x4] = []
        for k in 0..<3 {
            var turn = simd_quatf(angle: -s.flex[f][k], axis: V3(1, 0, 0))
            if k == 0 { turn = simd_quatf(angle: -s.spread[f], axis: V3(0, 1, 0)) * (f == 0 ? simd_quatf(angle: s.thumbRoll, axis: V3(0, 0, 1)) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) * turn
                out.append(HandRig.matrix(HandRig.rotation(f, 0) * turn, HandRig.points[f][0])); continue }
            let r = HandRig.rotation(f, k - 1).inverse
            out.append(out[k - 1] * HandRig.matrix(r * HandRig.rotation(f, k) * turn, r.act(HandRig.points[f][k] - HandRig.points[f][k - 1])))
        }
        return out
    }
    static func length(_ f: Int, _ s: Int) -> Float { distance(HandRig.points[f][s], HandRig.points[f][s + 1]) }
    /// Thickness toward the palm, where the soft pads are.
    static func thickness(_ f: Int, _ s: Int, _ t: Float) -> Float {
        let r = HandRig.radii[f]; return r[s] + (r[s + 1] - r[s]) * t + (s < 2 ? 0.0026 : 0.0014) * 4 * t * (1 - t)
    }
    /// Free space between a finger bone and the pole. Negative means the finger is inside it.
    static func gap(_ f: Int, _ s: Int, _ bones: [simd_float4x4], _ c: V3, _ radius: Float, from: Float = 0, to: Float = 1) -> Float {
        (0...6).map { i -> Float in
            let t = from + (to - from) * Float(i) / 6, p = bones[s] * SIMD4(0, 0, -t * length(f, s), 1)
            return simd_length(SIMD2(p.y - c.y, p.z - c.z)) - radius - thickness(f, s, t)
        }.min()!
    }

    /// A whole-hand grip, as on a bow's handle.
    static func handle(radius: Float) -> Grip {
        var c = V3(0.004, 0, -0.066)
        while c.y > -0.08, stride(from: Float(-0.022), through: 0.034, by: 0.007).contains(where: { HandSurface.field(V3($0, c.y, c.z)) < radius - 0.0008 }) { c.y -= 0.0005 }
        var s = HandShape(); s.flex = Array(repeating: .zero, count: 5)
        for f in 1..<5 { for (k, limit) in [Float(1.5), 1.75, 1.1].enumerated() {
            while s.flex[f][k] < limit, gap(f, k, chain(f, s), c, radius) > 0 { s.flex[f][k] += 0.015 }
        } }
        // The thumb wraps the other way: try many positions and keep the one that lies on the pole.
        let index = chain(1, s); var best = Float.infinity, thumb = s
        for a in stride(from: Float(-0.9), through: 0.9, by: 0.15) { for b in stride(from: Float(-0.2), through: 1.0, by: 0.15) {
            for d in stride(from: Float(0), through: 0.9, by: 0.18) { for e in stride(from: Float(0), through: 0.8, by: 0.2) { for r in [Float(0), 0.4, 0.8] {
                var t = s; t.spread[0] = a; t.flex[0] = V3(b, d, e); t.thumbRoll = r
                let bones = chain(0, t), g = (0..<3).map { gap(0, $0, bones, c, radius) }
                var cost = abs(g[2]) + abs(g[1]) * 0.5 + (abs(a) + abs(b) + d + e + r) * 0.0009
                for v in g { cost += max(-v, 0) * 6 }
                let tip = bones[2] * SIMD4(0, 0, -length(0, 2), 1); cost += max(-tip.x - 0.047, 0) * 0.6 + max(tip.z - c.z + 0.012, 0) * 0.8      // around the pole, not along it
                for i in 0...2 {      // never through the index finger
                    let p = bones[2] * SIMD4(0, 0, -length(0, 2) * Float(i) / 2, 1)
                    for k in 0..<3 { for j in 0...2 { let q = index[k] * SIMD4(0, 0, -length(1, k) * Float(j) / 2, 1); cost += max(0.0185 - distance(p, q), 0) * 4 } }
                }
                if cost < best { best = cost; thumb = t }
            } } }
        } }
        return Grip(shape: thumb, center: c)
    }

    /// Three fingers hooked on a string, with the arrow between the first two.
    static func string(radius: Float) -> Grip {
        var s = HandShape(); s.flex = [V3(0.55, 0.5, 0.35), .zero, V3(0.30, 1.30, 0.55), .zero, V3(1.25, 1.55, 0.8)]; s.spread[0] = 0.35
        let m = chain(2, s), t: Float = 0.88, l = length(2, 1)
        let p = m[1] * SIMD4(0, -(thickness(2, 1, t) + radius), -t * l, 1), c = V3(HandSkinGap.arrow, p.y, p.z)
        for f in [1, 3] {
            var best = Float.infinity, pick = V3.zero
            for a in stride(from: Float(-0.1), through: 1.0, by: 0.02) { for b in stride(from: Float(0.7), through: 1.7, by: 0.02) {
                var q = s; q.flex[f] = V3(a, b, b * 0.42)
                let bones = chain(f, q), g = min(gap(f, 1, bones, c, radius), gap(f, 2, bones, c, radius), gap(f, 0, bones, c, radius))
                let near = bones[1] * SIMD4(0, 0, -0.88 * length(f, 1), 1), off = distance(SIMD2(near.y, near.z), SIMD2(c.y, c.z)) - thickness(f, 1, 0.88) - radius
                let cost = abs(g) * 3 + abs(off) + abs(a - 0.30) * 0.001
                if cost < best { best = cost; pick = q.flex[f] }
            } }
            s.flex[f] = pick
        }
        return Grip(shape: s, center: c)
    }
}
/// Where the arrow passes between the index and middle fingers, in the hand's own X.
enum HandSkinGap { static let arrow: Float = -0.0175 }
