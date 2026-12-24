import Dispatch
import Foundation
import simd

/// The skin as one continuous distance field, turned into one seamless mesh.
struct HandMesh {
    var positions: [V3] = [], normals: [V3] = [], tangents: [V3] = [], uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []
    /// Four joints per vertex.
    var joints: [SIMD4<Int32>] = [], weights: [SIMD4<Float>] = []

    /// Direction of the texture's U on the skin.
    static func tangent(_ n: V3) -> V3 {
        let t = V3(1, 0, 0) - n * n.x
        return length(t) > 0.05 ? normalize(t) : normalize(V3(0, -n.x, 0) - n * dot(n, V3(0, -n.x, 0)))
    }
}

enum HandSurface {
    static let low = V3(-0.099, -0.046, -0.200), high = V3(0.061, 0.046, 0.170)

    static func smin(_ a: Float, _ b: Float, _ k: Float) -> Float { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k * 0.25 }
    static func ramp(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }

    static func roundCone(_ p: V3, _ a: V3, _ b: V3, _ r1: Float, _ r2: Float) -> Float {
        let ba = b - a, l2 = dot(ba, ba), rr = r1 - r2, a2 = l2 - rr * rr, il2 = 1 / l2
        let pa = p - a, y = dot(pa, ba), z = y - l2, q = pa * l2 - ba * y, x2 = dot(q, q), y2 = y * y * l2, z2 = z * z * l2
        let k = (rr < 0 ? -1 : 1) * rr * rr * x2
        if (z < 0 ? -1 : 1) * a2 * z2 > k { return (x2 + z2).squareRoot() * il2 - r2 }
        if (y < 0 ? -1 : 1) * a2 * y2 < k { return (x2 + y2).squareRoot() * il2 - r1 }
        return ((x2 * a2 * il2).squareRoot() + y * rr) * il2 - r1
    }

    static func finger(_ f: Int, _ p: V3) -> Float {
        let q = HandRig.points[f], r = HandRig.radii[f], up = HandRig.ups[f]
        var d = roundCone(p, q[0], q[1], r[0], r[1])
        d = smin(d, roundCone(p, q[1], q[2], r[1], r[2]), 0.0015)
        d = smin(d, roundCone(p, q[2], q[3], r[2], r[3]), 0.0015)
        d = smin(d, length(p - q[1] - up * 0.0013) - r[1] * 0.93, 0.0035)                 // middle knuckle
        for s in (f == 0 ? 1 : 0)..<2 { let c = simd_mix(q[s], q[s + 1], V3(repeating: 0.52)); d = smin(d, length(p - c + up * 0.0026) - r[s + 1] * 0.95, 0.007) }  // soft pads
        d = smin(d, length(p - simd_mix(q[2], q[3], V3(repeating: 0.72)) + up * 0.0022) - r[3] * 1.0, 0.006)
        return d
    }
    /// The four palm bones, without the thumb's side.
    static func palmCore(_ p: V3) -> Float {
        var d: Float = 1
        for f in 1..<5 {
            let m = HandRig.points[f][0]
            d = smin(d, roundCone(p, V3(m.x * 0.62, 0.001, -0.012), m - V3(0, 0.0015, 0), 0.0135, 0.0112), 0.016)
            d = smin(d, length(p - m - V3(0, 0.0022, -0.001)) - 0.0094, 0.007)                        // knuckle
        }
        d = smin(d, roundCone(p, V3(0.022, -0.008, -0.018), V3(0.031, -0.008, -0.062), 0.0135, 0.0110), 0.014)
        return d
    }
    static func field(_ p: V3) -> Float {
        var palm = palmCore(p)
        palm = smin(palm, roundCone(p, V3(-0.018, -0.009, -0.020), V3(-0.040, -0.013, -0.050), 0.0155, 0.0128), 0.018)
        palm = smin(palm, roundCone(p * V3(1, 1.38, 1), V3(0, 0, 0.004), V3(0.004, 0, 0.24), 0.0262, 0.0400) * 0.82, 0.024)
        if p.y < 0 { let a = (p.x + 0.001) / 0.017, b = (p.z + 0.052) / 0.022; palm += 0.0032 * exp(-a * a - b * b) }
        else {
            for f in 1..<5 {                                                                          // tendons
                let m = HandRig.points[f][0], a = SIMD2(m.x * 0.35, -0.005), b = SIMD2(m.x, m.z), q = SIMD2(p.x, p.z)
                let t = min(max(dot(q - a, b - a) / dot(b - a, b - a), 0), 1), d = distance(q, a + (b - a) * t)
                palm -= 0.0007 * exp(-(d / 0.0030) * (d / 0.0030)) * ramp(0.05, 0.4, t) * (1 - ramp(0.80, 1, t))
            }
        }
        var d: Float = 1
        for f in 0..<5 { d = smin(d, smin(palm, finger(f, p), f == 0 ? 0.012 : 0.0085), 0.0012) }
        return max(d, p.z - 0.163)      // The forearm ends here, always out of view.
    }
    static func normal(_ p: V3, _ e: Float = 0.0004) -> V3 {
        let a = V3(1, -1, -1), b = V3(-1, -1, 1), c = V3(-1, 1, -1), d = V3(1, 1, 1)
        return normalize(a * field(p + a * e) + b * field(p + b * e) + c * field(p + c * e) + d * field(p + d * e))
    }

    static func skin(_ p: V3) -> (SIMD4<Int32>, SIMD4<Float>) {
        var w = [Float](repeating: 0, count: HandRig.jointCount)
        let ds = (0..<5).map { finger($0, p) }, palm = palmCore(p), nearest = min(ds.min()!, palm)
        var share = ds.enumerated().map { exp(-($0.element - nearest) / ($0.offset == 0 ? 0.004 : 0.0016)) } + [exp(-(palm - nearest) / 0.004)]
        let total = share.reduce(0, +); share = share.map { $0 / total }
        w[HandRig.hand] += share[5]
        func split(_ t: Float) -> (Float, Float, Float) { (max(0, 1 - 2 * t), 1 - abs(2 * t - 1), max(0, 2 * t - 1)) }
        for f in 0..<5 {
            var mass = share[f], previous = HandRig.hand
            for s in 0..<3 {
                let dir = s == 0 ? HandRig.direction(f, 0) : normalize(HandRig.direction(f, s) + HandRig.direction(f, s - 1))
                let width = s == 0 ? (f == 0 ? 0.016 : 0.0095) : HandRig.radii[f][s] * 0.62
                let (a, h, c) = split(ramp(-width, width, dot(p - HandRig.points[f][s], dir)))
                w[previous] += mass * a; w[HandRig.half(f, s)] += mass * h; mass *= c; previous = HandRig.bone(f, s)
            }
            w[previous] += mass
        }
        let (a, h, c) = split(ramp(-0.020, 0.022, p.z)), rest = w[HandRig.hand]
        w[HandRig.hand] = rest * a; w[HandRig.forearmHalf] = rest * h; w[HandRig.forearm] = rest * c
        let top = w.indices.sorted { w[$0] > w[$1] }.prefix(4).map { $0 }
        let v = SIMD4(w[top[0]], w[top[1]], w[top[2]], w[top[3]])
        return (SIMD4(Int32(top[0]), Int32(top[1]), Int32(top[2]), Int32(top[3])), v / v.sum())
    }

    /// Surface nets on a grid, then every vertex is moved onto the exact surface.
    static func build(cell: Float = 0.0015) -> HandMesh {
        let size = high - low, nx = Int(size.x / cell) + 1, ny = Int(size.y / cell) + 1, nz = Int(size.z / cell) + 1
        func at(_ x: Int, _ y: Int, _ z: Int) -> V3 { low + V3(Float(x), Float(y), Float(z)) * cell }
        var grid = [Float](repeating: 1, count: nx * ny * nz)
        grid.withUnsafeMutableBufferPointer { g in
            let out = SendableBox(g)
            // Coarse blocks far from the skin are skipped.
            DispatchQueue.concurrentPerform(iterations: (nz + 5) / 6) { bz in
                for by in stride(from: 0, to: ny, by: 6) { for bx in stride(from: 0, to: nx, by: 6) {
                    let c = field(at(bx, by, bz * 6) + V3(repeating: 2.5 * cell)), far = abs(c) > 7.5 * cell
                    for z in bz * 6..<min(bz * 6 + 6, nz) { for y in by..<min(by + 6, ny) { for x in bx..<min(bx + 6, nx) {
                        out.value[(z * ny + y) * nx + x] = far ? c : field(at(x, y, z))
                    } } }
                } }
            }
        }
        var ids = [Int32](repeating: -1, count: nx * ny * nz), raw: [V3] = []
        for z in 0..<nz - 1 { for y in 0..<ny - 1 { for x in 0..<nx - 1 {
            let i = (z * ny + y) * nx + x
            var v = [Float](repeating: 0, count: 8), inside = 0
            for c in 0..<8 { v[c] = grid[i + (c & 1) + (c >> 1 & 1) * nx + (c >> 2) * nx * ny]; if v[c] < 0 { inside += 1 } }
            guard inside > 0, inside < 8 else { continue }
            var sum = V3.zero, n: Float = 0
            for a in 0..<8 { for bit in [1, 2, 4] where a & bit == 0 {
                let b = a | bit; guard (v[a] < 0) != (v[b] < 0) else { continue }
                let t = v[a] / (v[a] - v[b]), pa = V3(Float(a & 1), Float(a >> 1 & 1), Float(a >> 2)), pb = V3(Float(b & 1), Float(b >> 1 & 1), Float(b >> 2))
                sum += pa + (pb - pa) * t; n += 1
            } }
            ids[i] = Int32(raw.count); raw.append(at(x, y, z) + sum / n * cell)
        } } }
        var quads: [SIMD4<Int32>] = []
        for z in 1..<nz - 1 { for y in 1..<ny - 1 { for x in 1..<nx - 1 {
            let i = (z * ny + y) * nx + x, s = grid[i] < 0
            for (o, u, v) in [(1, nx, nx * ny), (nx, nx * ny, 1), (nx * ny, 1, nx)] where s != (grid[i + o] < 0) {
                let q = SIMD4(ids[i - u - v], ids[i - v], ids[i], ids[i - u])
                quads.append(s ? q : SIMD4(q.w, q.z, q.y, q.x))
            }
        } } }
        let count = raw.count
        var normals = [V3](repeating: .zero, count: count), joints = [SIMD4<Int32>](repeating: .zero, count: count), weights = [SIMD4<Float>](repeating: .zero, count: count)
        raw.withUnsafeMutableBufferPointer { rp in normals.withUnsafeMutableBufferPointer { np in joints.withUnsafeMutableBufferPointer { jp in weights.withUnsafeMutableBufferPointer { wp in
            let r = SendableBox(rp), n = SendableBox(np), j = SendableBox(jp), w = SendableBox(wp)
            DispatchQueue.concurrentPerform(iterations: 64) { k in
                for i in stride(from: k, to: count, by: 64) {
                    var p = r.value[i]
                    for _ in 0..<2 { p -= normal(p) * min(max(field(p), -cell), cell) }
                    r.value[i] = p; n.value[i] = normal(p, 0.0006); (j.value[i], w.value[i]) = skin(p)
                }
            }
        } } } }
        // Two texture charts, the back and the palm side. Vertices on the border appear in both.
        var mesh = HandMesh(), map = [[Int32]](repeating: [Int32](repeating: -1, count: count), count: 2)
        func vertex(_ i: Int, _ chart: Int) -> UInt32 {
            if map[chart][i] < 0 {
                map[chart][i] = Int32(mesh.positions.count)
                mesh.positions.append(raw[i]); mesh.normals.append(normals[i]); mesh.tangents.append(HandMesh.tangent(normals[i]))
                mesh.uvs.append(uv(raw[i], chart)); mesh.joints.append(joints[i]); mesh.weights.append(weights[i])
            }
            return UInt32(map[chart][i])
        }
        for q in quads {
            let c = [Int(q.x), Int(q.y), Int(q.z), Int(q.w)], chart = c.reduce(Float(0)) { $0 + normals[$1].y } >= 0 ? 0 : 1
            let v = c.map { vertex($0, chart) }
            let flat = distance(raw[c[0]], raw[c[2]]) < distance(raw[c[1]], raw[c[3]])
            mesh.indices += flat ? [v[0], v[1], v[2], v[0], v[2], v[3]] : [v[1], v[2], v[3], v[1], v[3], v[0]]
        }
        return mesh
    }
    static func uv(_ p: V3, _ chart: Int) -> SIMD2<Float> {
        SIMD2((0.01 + 0.98 * (p.x - low.x) / (high.x - low.x) + Float(chart)) * 0.5, 0.005 + 0.99 * (p.z - low.z) / (high.z - low.z))
    }
}

/// Lets worker threads write to separate places in one buffer.
struct SendableBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
