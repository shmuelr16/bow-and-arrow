import simd

typealias V3 = SIMD3<Float>

/// Finger angles in radians. Finger order: thumb, index, middle, ring, little.
struct HandShape: Equatable {
    /// Bend of each joint toward the palm: knuckle, middle joint, end joint.
    var flex: [V3] = Array(repeating: V3(0.08, 0.12, 0.08), count: 5)
    /// Sideways angle at the knuckle. Positive is away from the thumb.
    var spread: [Float] = Array(repeating: 0, count: 5)
    var thumbRoll: Float = 0
    /// Wrist bend toward the palm, and sideways.
    var wrist: SIMD2<Float> = .zero

    static func mix(_ a: HandShape, _ b: HandShape, _ t: Float) -> HandShape { mix(a, b, fingers: Array(repeating: t, count: 5), wrist: t) }
    static func mix(_ a: HandShape, _ b: HandShape, fingers t: [Float], wrist: Float) -> HandShape {
        var o = a
        for f in 0..<5 { o.flex[f] = simd_mix(a.flex[f], b.flex[f], V3(repeating: t[f])); o.spread[f] = a.spread[f] + (b.spread[f] - a.spread[f]) * t[f] }
        o.thumbRoll = a.thumbRoll + (b.thumbRoll - a.thumbRoll) * t[0]
        o.wrist = a.wrist + (b.wrist - a.wrist) * wrist
        return o
    }
}

/// The skeleton of a right hand in metres. Palm down: fingers toward -Z, back of the hand +Y, thumb toward -X.
/// The left hand is the same one, mirrored in X.
enum HandRig {
    /// Joint, joint, joint, tip centre for each finger.
    static let points: [[V3]] = [
        [V3(-0.021, -0.008, -0.022), V3(-0.050, -0.014, -0.056), V3(-0.069, -0.016, -0.084), V3(-0.082, -0.017, -0.106)],
        [V3(-0.0265, 0.003, -0.092), V3(-0.0305, 0.002, -0.135), V3(-0.0325, 0.0005, -0.160), V3(-0.034, -0.001, -0.1775)],
        [V3(-0.0045, 0.005, -0.096), V3(-0.0045, 0.004, -0.143), V3(-0.0045, 0.002, -0.172), V3(-0.0045, 0.000, -0.190)],
        [V3(0.0165, 0.003, -0.090), V3(0.0195, 0.002, -0.133), V3(0.0215, 0.000, -0.160), V3(0.0225, -0.001, -0.178)],
        [V3(0.0355, -0.002, -0.079), V3(0.0425, -0.003, -0.112), V3(0.0465, -0.004, -0.132), V3(0.0490, -0.005, -0.1475)]]
    static let radii: [[Float]] = [
        [0.0150, 0.0118, 0.0104, 0.0082], [0.0100, 0.0090, 0.0079, 0.0066], [0.0102, 0.0092, 0.0081, 0.0068],
        [0.0097, 0.0086, 0.0076, 0.0064], [0.0085, 0.0074, 0.0066, 0.0056]]
    static let ups: [V3] = [normalize(V3(-0.55, 0.80, 0.10)), V3(0, 1, 0), V3(0, 1, 0), V3(0, 1, 0), normalize(V3(0.10, 1, 0))]

    static let hand = 0, forearmHalf = 1, forearm = 2, jointCount = 33
    /// Every bend has a helper joint turning halfway, which keeps the skin full instead of pinching.
    static func half(_ f: Int, _ s: Int) -> Int { 3 + 2 * (3 * f + s) }
    static func bone(_ f: Int, _ s: Int) -> Int { half(f, s) + 1 }

    static let parents: [Int?] = {
        var p: [Int?] = Array(repeating: 0, count: jointCount); p[0] = nil
        for f in 0..<5 { for s in 0..<3 { let q = s == 0 ? hand : bone(f, s - 1); p[half(f, s)] = q; p[bone(f, s)] = q } }
        return p
    }()
    static let names: [String] = {
        var n = ["hand", "forearmHalf", "forearm"]
        for f in ["thumb", "index", "middle", "ring", "little"] { for s in ["Knuckle", "Middle", "End"] { n += [f + s + "Half", f + s] } }
        return n
    }()

    static func direction(_ f: Int, _ s: Int) -> V3 { normalize(points[f][s + 1] - points[f][s]) }
    static func rotation(_ f: Int, _ s: Int) -> simd_quatf {
        let z = -direction(f, s), y = normalize(ups[f] - z * dot(ups[f], z))
        return simd_quatf(simd_float3x3(cross(y, z), y, z))
    }
    static let restRotations: [simd_quatf] = {
        var r = Array(repeating: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), count: jointCount)
        for f in 0..<5 { for s in 0..<3 { r[half(f, s)] = rotation(f, s); r[bone(f, s)] = r[half(f, s)] } }
        return r
    }()
    static let restPositions: [V3] = {
        var p = Array(repeating: V3.zero, count: jointCount)
        for f in 0..<5 { for s in 0..<3 { p[half(f, s)] = points[f][s]; p[bone(f, s)] = points[f][s] } }
        return p
    }()
    static func matrix(_ r: simd_quatf, _ t: V3) -> simd_float4x4 { var m = simd_float4x4(r); m.columns.3 = SIMD4(t, 1); return m }
    static let inverseBind: [simd_float4x4] = (0..<jointCount).map { matrix(restRotations[$0], restPositions[$0]).inverse }

    /// Each joint relative to its parent.
    static func locals(_ shape: HandShape) -> [(rotation: simd_quatf, translation: V3)] {
        let identity = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), X = V3(1, 0, 0), Y = V3(0, 1, 0), Z = V3(0, 0, 1)
        return (0..<jointCount).map { j in
            guard let p = parents[j] else { return (identity, .zero) }
            var turn = identity, isHalf = false
            if j <= forearm {
                turn = simd_quatf(angle: shape.wrist.x, axis: X) * simd_quatf(angle: shape.wrist.y, axis: Y); isHalf = j == forearmHalf
            } else {
                let k = (j - 3) / 2, f = k / 3, s = k % 3; isHalf = (j - 3) % 2 == 0
                turn = simd_quatf(angle: -shape.flex[f][s], axis: X)
                if s == 0 { turn = simd_quatf(angle: -shape.spread[f], axis: Y) * (f == 0 ? simd_quatf(angle: shape.thumbRoll, axis: Z) : identity) * turn }
            }
            if isHalf { turn = simd_slerp(identity, turn, 0.5) }
            let inv = restRotations[p].inverse
            return (inv * restRotations[j] * turn, inv.act(restPositions[j] - restPositions[p]))
        }
    }
    static func worlds(_ shape: HandShape) -> [simd_float4x4] {
        let l = locals(shape); var w: [simd_float4x4] = []
        for j in 0..<jointCount { let m = matrix(l[j].rotation, l[j].translation); w.append(parents[j].map { w[$0] * m } ?? m) }
        return w
    }
}
