import CoreGraphics
import Foundation
import Dispatch
import Foundation
import simd

/// Paints the skin: colour, fine relief and shine, all worked out from the place on the hand.
struct HandTextures { let color, normal, roughness, glow: SkinImage }
#if os(Windows)
/// A square picture, four bytes for each pixel.
struct SkinImage { let size: Int, bytes: [UInt8] }
#else
typealias SkinImage = CGImage
#endif

enum HandSkin {
    static func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
        var h = UInt32(bitPattern: x &* 374761393 &+ y &* 668265263 &+ z &* 1274126177); h = (h ^ (h >> 13)) &* 1274126177
        return Float((h ^ (h >> 16)) & 0xffff) / 65535
    }
    static func noise(_ p: V3) -> Float {
        let f = p.rounded(.down), i = SIMD3<Int32>(Int32(f.x), Int32(f.y), Int32(f.z)); var t = p - f; t = t * t * (3 - 2 * t)
        func l(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
        func e(_ y: Int32, _ z: Int32) -> Float { l(hash(i.x, i.y &+ y, i.z &+ z), hash(i.x &+ 1, i.y &+ y, i.z &+ z), t.x) }
        return l(l(e(0, 0), e(1, 0), t.y), l(e(0, 1), e(1, 1), t.y), t.z) * 2 - 1
    }
    static func bell(_ x: Float, _ w: Float) -> Float { let a = x / w; return a * a > 12 ? 0 : exp(-a * a) }
    static func path(_ p: SIMD2<Float>, _ pts: [SIMD2<Float>]) -> Float {
        var d: Float = 1
        for i in 0..<pts.count - 1 { let a = pts[i], b = pts[i + 1] - a; d = min(d, distance(p, a + b * min(max(dot(p - a, b) / dot(b, b), 0), 1))) }
        return d
    }
    /// A smooth curve through three points.
    static func curve(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> [SIMD2<Float>] {
        let m: SIMD2<Float> = b * 2 - (a + c) * 0.5
        return (0...10).map { (i: Int) -> SIMD2<Float> in
            let t = Float(i) / 10, u = 1 - t
            let ends: SIMD2<Float> = a * (u * u) + c * (t * t)
            return ends + m * (2 * t * u)
        }
    }
    static let palmLines: [(pts: [SIMD2<Float>], depth: Float)] = [
        (curve(SIMD2(0.043, -0.064), SIMD2(0.014, -0.070), SIMD2(-0.014, -0.086)), 1),
        (curve(SIMD2(-0.034, -0.070), SIMD2(-0.004, -0.060), SIMD2(0.030, -0.040)), 0.9),
        (curve(SIMD2(-0.034, -0.071), SIMD2(-0.009, -0.052), SIMD2(-0.006, -0.012)), 1.1),
        (curve(SIMD2(0.004, -0.030), SIMD2(0.004, -0.050), SIMD2(0.001, -0.066)), 0.35)]
    static let veins: [[SIMD2<Float>]] = [
        curve(SIMD2(-0.012, 0.060), SIMD2(-0.016, 0.010), SIMD2(-0.012, -0.040)), curve(SIMD2(-0.012, -0.040), SIMD2(-0.014, -0.060), SIMD2(-0.016, -0.084)),
        curve(SIMD2(0.012, 0.070), SIMD2(0.016, 0.000), SIMD2(0.010, -0.036)), curve(SIMD2(0.010, -0.036), SIMD2(0.004, -0.056), SIMD2(0.006, -0.082)),
        curve(SIMD2(0.012, -0.030), SIMD2(0.024, -0.046), SIMD2(0.027, -0.074)), curve(SIMD2(-0.012, -0.034), SIMD2(0.000, -0.028), SIMD2(0.012, -0.030)),
        curve(SIMD2(-0.016, 0.100), SIMD2(-0.004, 0.080), SIMD2(0.012, 0.070))]

    struct Place { var f = -1, s = 0; var along: V3 = .zero, x: Float = 0, y: Float = 0; var nail: Float = 1 }
    /// Where a point sits on its finger: distance along from each joint, across, and up.
    static func place(_ p: V3) -> Place {
        var best = Place(), d = min(HandSurface.palmCore(p), 0.02)
        for f in 0..<5 { let q = HandSurface.finger(f, p); if q < d { d = q; best.f = f } }
        guard best.f >= 0 else { return best }
        return locate(p, best.f)
    }
    static func locate(_ p: V3, _ f: Int) -> Place {
        var o = Place(); o.f = f
        let q = HandRig.points[f]
        for s in 0..<3 { o.along[s] = dot(p - q[s], HandRig.direction(f, s)) }
        o.s = o.along.z > 0 ? 2 : o.along.y > 0 ? 1 : 0
        let r = HandRig.rotation(f, o.s), v = r.inverse.act(p - q[o.s]); o.x = v.x; o.y = v.y
        if o.along.z > 0, o.y > 0 {
            let len = distance(q[2], q[3]), tip = HandRig.radii[f][3]
            let c = SIMD2(o.x, o.along.z - (len - tip * 0.10)), h = SIMD2(tip * 0.80, tip * 1.05), k = tip * 0.72
            let e = simd_abs(c) - h + SIMD2(repeating: k)
            o.nail = length(simd_max(e, .zero)) + min(max(e.x, e.y), 0) - k
        }
        return o
    }

    /// Relief in metres. `ink` is how much creases darken the skin, `vein` how much a vein shows.
    static func relief(_ p: V3, _ f: Int, back: Float) -> (h: Float, ink: Float, vein: Float) {
        var h: Float = 0, ink: Float = 0, vein: Float = 0
        let wob = noise(p * 260) * 0.0007 + noise(p * 700) * 0.00022
        // Fine criss-cross of skin, stronger on the back of the hand.
        let a = noise(V3(p.x * 2300 + p.z * 900, p.y * 1500, p.z * 900)), b = noise(V3(p.x * 900 - p.z * 2100, p.y * 1500, p.z * 1100 + 40))
        h -= (abs(a) < 0.16 ? 0.000030 * (1 - abs(a) / 0.16) : 0) + (abs(b) < 0.16 ? 0.000030 * (1 - abs(b) / 0.16) : 0)
        h += noise(p * 1500) * 0.000014 + noise(p * 420) * 0.00005
        func line(_ d: Float, _ w: Float, _ depth: Float, _ dark: Float) { let g = bell(d, w); h -= depth * g; ink = max(ink, dark * g) }
        if f >= 0 {
            let o = locate(p, f), r = HandRig.radii[f][min(o.s + 1, 3)]
            if back > 0 {
                let fade = back * bell(o.x, r * 0.95) * (f == 0 ? 0.35 : 1)
                for k in -4...4 {
                    let own = fade * (0.55 + 0.45 * noise(V3(Float(k) * 7.3, Float(f) * 3.1, o.x * 420)))      // loose skin over the middle knuckle
                    let c = Float(k) * 0.00165 + (k > 0 ? 1 : -1) * 0.030 * o.x * o.x / 0.009 * 3
                    line(o.along.y - c + wob * 0.7, 0.00026, 0.00015 * own * (1 - abs(Float(k)) * 0.15), 0.24 * own)
                }
                for k in -1...1 { line(o.along.z - Float(k) * 0.0015 + wob, 0.00024, 0.00009 * fade, 0.18 * fade) }
            }
            if back < 1 {
                let fade = 1 - back
                for (j, c) in [(1, Float(0.0009)), (1, -0.0010), (2, 0)] where f > 0 || j == 2 { line(o.along[j] - c + wob * 0.8, 0.00036, 0.00034 * fade, 0.62 * fade) }
                if f > 0 { for c in [Float(0.0195), 0.0215] { line(o.along.x - c + wob, 0.00038, 0.00030 * fade, 0.55 * fade) } }
                if o.along.z > 0.001 {  // fingerprints
                    let c = SIMD2(o.x, o.along.z - distance(HandRig.points[f][2], HandRig.points[f][3]) * 0.75)
                    h += 0.000016 * fade * sin((length(c * SIMD2(1, 0.62)) + noise(p * 330) * 0.0006) * 2 * .pi / 0.00052)
                }
            }
        }
        let q = SIMD2(p.x, p.z)
        if back < 1, f <= 0 {
            for l in palmLines { line(path(q, l.pts) + abs(wob) * 0.6, 0.00055, 0.00042 * l.depth * (1 - back), 0.55 * l.depth * (1 - back)) }
            for z in [Float(0.0045), 0.0095] { line(p.z - z + wob * 0.5, 0.0005, 0.00018 * (1 - back), 0.22 * (1 - back)) }
        }
        if back > 0, f < 0 || f > 0 {
            for v in veins { vein = max(vein, bell(path(q, v) + noise(p * 120) * 0.0006, 0.0021)) }
            vein *= back * (0.55 + 0.45 * noise(p * 45)); h += 0.00042 * vein
            for f in 1..<5 {    // creases over the big knuckles
                let m = HandRig.points[f][0], d = q - SIMD2(m.x, m.z)
                for k in -1...1 { line(d.y - Float(k) * 0.0026 + wob * 2, 0.0005, 0.00010 * back * bell(d.x, 0.006), 0.16 * back * bell(d.x, 0.006)) }
            }
        }
        return (h, ink, vein)
    }

    static func bake(_ mesh: HandMesh, size: Int = 2048) -> HandTextures {
        let n = size * size
        var pos = [V3](repeating: V3(repeating: 9), count: n), nor = [V3](repeating: .zero, count: n)
        for t in stride(from: 0, to: mesh.indices.count, by: 3) {
            let i = [Int(mesh.indices[t]), Int(mesh.indices[t + 1]), Int(mesh.indices[t + 2])], u = i.map { mesh.uvs[$0] * Float(size) }
            let e1 = u[1] - u[0], e2 = u[2] - u[0], area = e1.x * e2.y - e1.y * e2.x
            guard abs(area) > 1e-5 else { continue }
            // Reaches 3 pixels past each triangle, so filtering at chart edges finds skin and not background.
            let pad: Float = 3, x0 = max(Int(min(u[0].x, u[1].x, u[2].x) - pad), 0), x1 = min(Int(max(u[0].x, u[1].x, u[2].x) + pad), size - 1)
            let y0 = max(Int(min(u[0].y, u[1].y, u[2].y) - pad), 0), y1 = min(Int(max(u[0].y, u[1].y, u[2].y) + pad), size - 1)
            for y in y0...y1 { for x in x0...x1 {
                let q = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - u[0]
                var b = (q.x * e2.y - q.y * e2.x) / area, c = (e1.x * q.y - e1.y * q.x) / area
                let k = y * size + x, inside = b >= -0.001 && c >= -0.001 && b + c <= 1.001
                guard inside || nor[k] == .zero else { continue }
                if !inside { b = min(max(b, 0), 1); c = min(max(c, 0), 1 - b) }
                pos[k] = mesh.positions[i[0]] * (1 - b - c) + mesh.positions[i[1]] * b + mesh.positions[i[2]] * c
                nor[k] = normalize(mesh.normals[i[0]] * (1 - b - c) + mesh.normals[i[1]] * b + mesh.normals[i[2]] * c)
            } }
        }
        var color = [UInt8](repeating: 255, count: n * 4), normal = color, rough = color, glow = color
        color.withUnsafeMutableBufferPointer { cp in normal.withUnsafeMutableBufferPointer { np in rough.withUnsafeMutableBufferPointer { rp in glow.withUnsafeMutableBufferPointer { gp in
            let C = SendableBox(cp), N = SendableBox(np), R = SendableBox(rp), G = SendableBox(gp)
            func put(_ b: UnsafeMutableBufferPointer<UInt8>, _ k: Int, _ v: V3) { let q = simd_clamp(v, .zero, V3(repeating: 1)) * 255; b[k * 4] = UInt8(q.x); b[k * 4 + 1] = UInt8(q.y); b[k * 4 + 2] = UInt8(q.z) }
            DispatchQueue.concurrentPerform(iterations: size) { y in for x in 0..<size {
                let k = y * size + x
                guard nor[k] != .zero else { put(C.value, k, V3(0.8, 0.6, 0.5)); put(N.value, k, V3(0.5, 0.5, 1)); put(R.value, k, V3(repeating: 0.5)); put(G.value, k, .zero); continue }
                let p = pos[k], m = nor[k], T = HandMesh.tangent(m), B = cross(m, T)
                let o = place(p), up = o.f >= 0 ? HandRig.rotation(o.f, o.s).act(V3(0, 1, 0)) : V3(0, 1, 0)
                let back = HandSurface.ramp(-0.35, 0.25, dot(m, up)), e: Float = 0.00016
                // Nail plate, the groove around it and its free edge.
                func nailRelief(_ q: V3) -> Float { guard o.f >= 0, o.nail < 0.002, dot(m, up) > 0.1 else { return 0 }; let d = locate(q, o.f).nail; return 0.00028 * (1 - HandSurface.ramp(-0.0003, 0.0003, d)) - 0.00012 * bell(d - 0.00035, 0.00045) + 0.00010 * bell(d - 0.0011, 0.0006) }
                let isNail = o.f >= 0 && dot(m, up) > 0.1 ? 1 - HandSurface.ramp(-0.0002, 0.0002, o.nail) : 0
                let r0 = relief(p, o.f, back: back), quiet = 1 - isNail * 0.94
                let h0 = r0.h * quiet + nailRelief(p)
                let ht = relief(p + T * e, o.f, back: back).h * quiet + nailRelief(p + T * e), hb = relief(p + B * e, o.f, back: back).h * quiet + nailRelief(p + B * e)
                put(N.value, k, normalize(V3(-(ht - h0) / e, -(hb - h0) / e, 1)) * 0.5 + V3(repeating: 0.5))

                let blotch = noise(p * 95) * 0.5 + noise(p * 210) * 0.3 + noise(p * 600) * 0.2
                var c = simd_mix(V3(0.870, 0.655, 0.560), V3(0.815, 0.575, 0.450), V3(repeating: back))
                c *= 1 + blotch * 0.045
                var red: Float = 0.22 * max(blotch, 0)
                if o.f >= 0 {
                    red += 0.55 * back * (bell(o.along.y, 0.007) + 0.7 * bell(o.along.z, 0.005))
                    red += 0.55 * HandSurface.ramp(0.004, 0.020, o.along.z) * (1 - 0.4 * back)
                }
                for f in 1..<5 { let j = HandRig.points[f][0]; red += 0.40 * back * bell(distance(SIMD2(p.x, p.z), SIMD2(j.x, j.z)), 0.010) }
                if back < 0.5, o.f <= 0 { red += 0.30 * (bell(distance(SIMD2(p.x, p.z), SIMD2(-0.028, -0.034)), 0.018) + bell(distance(SIMD2(p.x, p.z), SIMD2(0.032, -0.040)), 0.018)) }
                c *= simd_mix(V3(repeating: 1), V3(1.0, 0.80, 0.77), V3(repeating: min(red, 1)))
                c = simd_mix(c, c * V3(0.80, 0.90, 0.95), V3(repeating: r0.vein * 0.36))
                c *= simd_mix(V3(repeating: 1), V3(0.66, 0.50, 0.46), V3(repeating: min(r0.ink, 1) * quiet))
                c = simd_mix(c, c * V3(0.86, 0.76, 0.70), V3(repeating: back * 0.45 * HandSurface.ramp(0.74, 0.92, noise(p * 620 + V3(9, 4, 2)))))      // faint freckles
                var shine = 0.44 + 0.07 * noise(p * 800) + 0.05 * (1 - back) + 0.10 * r0.ink
                if isNail > 0 {
                    let len = distance(HandRig.points[o.f][2], HandRig.points[o.f][3]), tip = HandRig.radii[o.f][3], v = o.along.z - (len - tip * 0.10)
                    var q = V3(0.885, 0.640, 0.585) * (1 + 0.012 * noise(V3(o.x * 2600, 0, 0)))
                    q = simd_mix(q, V3(0.94, 0.80, 0.75), V3(repeating: 0.6 * (1 - HandSurface.ramp(-0.0010, 0.0006, v + tip * 0.72 + o.x * o.x * 90))))
                    q = simd_mix(q, V3(0.95, 0.89, 0.82), V3(repeating: 0.8 * HandSurface.ramp(tip * 0.80, tip * 0.90, v)))
                    c = simd_mix(c, q, V3(repeating: isNail)); shine = shine + (0.26 - shine) * isNail
                }
                if o.f >= 0, dot(m, up) > 0.1 { c *= 1 - 0.20 * bell(o.nail - 0.0003, 0.0004) }
                put(C.value, k, c); put(R.value, k, V3(repeating: shine))
                // Light passing through: strong in thin fingertips and webs, weak in the thick palm.
                let thin = o.f >= 0 ? 0.45 + 0.55 * HandSurface.ramp(0, 0.03, o.along.y) : 0.22
                put(G.value, k, V3(0.95, 0.24, 0.12) * thin * (1 - 0.5 * isNail))
            } }
        } } } }
        #if os(Windows)
        func image(_ b: [UInt8]) -> SkinImage { SkinImage(size: size, bytes: b) }
        return HandTextures(color: image(color), normal: image(normal), roughness: image(rough), glow: image(glow))
        #else
        func image(_ b: [UInt8], _ space: CFString) -> CGImage {
            let provider = CGDataProvider(data: Data(b) as CFData)!
            return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: CGColorSpace(name: space)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        }
        return HandTextures(color: image(color, CGColorSpace.sRGB), normal: image(normal, CGColorSpace.linearSRGB), roughness: image(rough, CGColorSpace.linearSRGB), glow: image(glow, CGColorSpace.sRGB))
        #endif
    }
}
