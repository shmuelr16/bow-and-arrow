import AppKit
import RealityKit
import simd

/// The bow with its bending limbs and its string. In-game visual only.
@MainActor final class BowEntity {
    let entity = Entity()
    private let body: ModelEntity, string: [ModelEntity], serving: ModelEntity

    init() throws {
        let n = BowShape.bones, zero = Self.joints(0, 0)
        var names = ["riser"], parents: [Int?] = [nil]
        for side in ["upper", "lower"] { for i in 0..<n { names.append("\(side)\(i)"); parents.append(i == 0 ? 0 : names.count - 2) } }
        let world = Self.worlds(zero, parents)
        var m = HandMesh(); let around = 20
        // Rings from the lower tip to the upper tip.
        let steps = 3, half = n * steps, center = 14, rings = half * 2 + center * 2 + 1
        let rest = BowShape.limb(0)
        for r in 0..<rings {
            let k = r - (half + center), up: Float = k < 0 ? -1 : 1, a = abs(k)
            var y: Float, z: Float = 0, lean: Float = 0, width: Float = 0.0140, depth: Float = 0.0165, j = SIMD4<Int32>(0, 0, 0, 0), w = SIMD4<Float>(1, 0, 0, 0)
            if a <= center {
                y = BowShape.riser * Float(a) / Float(center); let t = HandSurface.ramp(0.055, 0.075, y)
                width += t * 0.0030; depth += t * 0.0035 + 0.0015 * HandSurface.ramp(0.03, 0.05, y) * (1 - t)
                if y > 0.095 { j = SIMD4(0, up > 0 ? 1 : Int32(n + 1), 0, 0); w = SIMD4(0.5, 0.5, 0, 0) }
            } else {
                let s = Float(a - center) / Float(steps), i = min(Int(s), n - 1), f = s - Float(i), t = s / Float(n)
                let p = simd_mix(rest[i], rest[i + 1], SIMD2(repeating: f)); y = p.x; z = p.y
                let before = i > 0 ? BowShape.lean[i - 1] : 0, after = i < n - 1 ? BowShape.lean[i + 1] : BowShape.lean[i]
                lean = f < 0.5 ? (before + BowShape.lean[i]) / 2 + (BowShape.lean[i] - before) * f : BowShape.lean[i] + (after - BowShape.lean[i]) * (f - 0.5)
                width = 0.0170 * (1 - t) + 0.0065 * t; depth = 0.0200 + (0.0062 - 0.0200) * HandSurface.ramp(0, 0.22, t); depth += (0.0042 - 0.0062) * HandSurface.ramp(0.3, 1, t)
                if t > 0.97 { width *= 0.75; depth *= 0.75 }
                let me = Int32((up > 0 ? 1 : n + 1) + i), prev: Int32 = i == 0 ? 0 : me - 1, next: Int32 = i < n - 1 ? me + 1 : me
                let b = max(0, 0.5 - f), c = max(0, f - 0.5); j = SIMD4(me, prev, next, 0); w = SIMD4(1 - b - c, b, c, 0)
            }
            let turn = simd_quatf(angle: up * lean, axis: V3(1, 0, 0))
            for q in 0...around {
                let u = Float(q % around) / Float(around) * 2 * .pi, e: Float = 0.75      // a rounded rectangle
                let cx = cos(u), sz = sin(u), x = (cx < 0 ? -1 : 1) * pow(abs(cx), e) * width, d = (sz < 0 ? -1 : 1) * pow(abs(sz), e) * depth
                m.positions.append(V3(0, y * up, z) + turn.act(V3(x, 0, d)))
                m.uvs.append(SIMD2(Float(q) / Float(around), Float(r) / Float(rings - 1))); m.joints.append(j); m.weights.append(w)
            }
        }
        let row = UInt32(around + 1)
        for r in 0..<UInt32(rings - 1) { for q in 0..<UInt32(around) {
            let a = r * row + q, b = a + 1, c = a + row, d = c + 1; m.indices += [a, c, b, b, c, d]
        } }
        for (r, flip) in [(UInt32(0), false), (UInt32(rings - 1), true)] { for q in 1..<UInt32(around - 1) { let a = r * row; m.indices += flip ? [a, a + q + 1, a + q] : [a, a + q, a + q + 1] } }
        m.smooth()
        let bones = SkinnedMesh.Bones(names: names, parents: parents, inverseBind: world.map(\.inverse), rest: zero)
        let grip = Float(center) * 0.62 / Float(rings - 1)
        let art = Paint.image(256, 2048) { u, v in
            let c = abs(v - 0.5), ring = c * Float(rings - 1)
            if c < grip {       // a leather wrap, wound at an angle
                let s = (v * Float(rings - 1) * 1.15 + u).truncatingRemainder(dividingBy: 1), edge = HandSurface.ramp(0, 0.12, s) * (1 - HandSurface.ramp(0.90, 1, s))
                return V3(0.30, 0.155, 0.085) * (0.45 + 0.55 * edge) * (1 + 0.16 * HandSkin.noise(V3(u * 60, v * 900, 0)))
            }
            for at in [Float(center) + 0.9, Float(center) + 14, Float(center + half) - 7] where abs(ring - at) < (at > 30 ? 1.1 : 0.8) {     // thread bindings
                return V3(0.20, 0.33, 0.24) * (0.72 + 0.28 * abs(sin(ring * 26)))
            }
            let g = HandSkin.noise(V3(cos(u * 6.283) * 3, sin(u * 6.283) * 3, v * 16)) * 0.6 + HandSkin.noise(V3(cos(u * 6.283) * 14, sin(u * 6.283) * 14, v * 22)) * 0.4
            var w = V3(0.42, 0.235, 0.125) * (1 + 0.30 * g); let side = abs(cos(u * 6.283))
            if side > 0.93 { w = V3(0.74, 0.55, 0.34) * (1 + 0.10 * g) }        // pale core showing on the sides
            return w
        }
        var wood = try Paint.material(art, roughness: 0.42); wood.clearcoat = .init(floatLiteral: 0.35); wood.clearcoatRoughness = .init(floatLiteral: 0.3)
        body = ModelEntity(mesh: try SkinnedMesh.make(m, bones: bones), materials: [wood]); entity.addChild(body)
        let cord = Paint.plain(V3(0.86, 0.80, 0.66), roughness: 0.6)
        string = (0..<3).map { _ in ModelEntity(mesh: .generateCylinder(height: 1, radius: Self.stringRadius), materials: [cord]) }
        serving = ModelEntity(mesh: .generateCylinder(height: 0.11, radius: Self.stringRadius * 1.35), materials: [Paint.plain(V3(0.45, 0.12, 0.10), roughness: 0.6)])
        for s in string { entity.addChild(s) }; entity.addChild(serving)
        set(draw: 0, held: false)
    }
    nonisolated static let stringRadius: Float = 0.0013

    /// `draw` may go slightly below zero while the string is swinging after a shot.
    func set(draw: Float, held: Bool) {
        let a = BowShape.bend(draw: draw, upper: true), b = BowShape.bend(draw: draw, upper: false)
        body.jointTransforms = Self.joints(a, b)
        let z = BowShape.braceZ + draw * BowShape.travel, up = BowShape.limb(a)[BowShape.bones], low = BowShape.limb(b)[BowShape.bones]
        let top = V3(0, BowShape.nockY + BowShape.above, z), bottom = V3(0, BowShape.nockY - BowShape.below, z)
        for (e, p, q) in [(string[0], V3(0, up.x, up.y), top), (string[1], top, bottom), (string[2], bottom, V3(0, -low.x, low.y))] {
            e.position = (p + q) / 2; e.scale = V3(1, distance(p, q), 1); e.orientation = simd_quatf(from: V3(0, 1, 0), to: normalize(p - q))
        }
        serving.position = (top + bottom) / 2; serving.scale.y = (BowShape.above + BowShape.below) / 0.11
    }
    private static func joints(_ upper: Float, _ lower: Float) -> [Transform] {
        var t = [Transform.identity]
        for (up, bend) in [(Float(1), upper), (Float(-1), lower)] { for i in 0..<BowShape.bones {
            let turn = (i == 0 ? BowShape.lean[0] : BowShape.lean[i] - BowShape.lean[i - 1]) + bend
            t.append(Transform(rotation: simd_quatf(angle: up * turn, axis: V3(1, 0, 0)), translation: V3(0, up * (i == 0 ? BowShape.riser : BowShape.bone), 0)))
        } }
        return t
    }
    private static func worlds(_ l: [Transform], _ parents: [Int?]) -> [simd_float4x4] {
        var w: [simd_float4x4] = []; for i in l.indices { w.append(parents[i].map { w[$0] * l[i].matrix } ?? l[i].matrix) }; return w
    }
}

/// An arrow with its nock at the origin, pointing toward -Z.
@MainActor enum ArrowModel {
    static let length: Float = 0.64
    static func make() throws -> Entity {
        let e = Entity(), lie = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0))
        func add(_ m: MeshResource, _ mat: PhysicallyBasedMaterial, _ z: Float) { let c = ModelEntity(mesh: m, materials: [mat]); c.orientation = lie; c.position.z = z; e.addChild(c) }
        // A glowing tail, so arrows in the target can be seen from the shooting line.
        var bright = Paint.plain(V3(0.72, 1, 0.35), roughness: 0.4); bright.emissiveColor = .init(color: NSColor(srgbRed: 0.6, green: 1, blue: 0.3, alpha: 1)); bright.emissiveIntensity = 0.8
        add(.generateCylinder(height: length - 0.02, radius: 0.0029), try Paint.material(Paint.image(64, 256) { u, v in V3(0.78, 0.60, 0.38) * (1 + 0.14 * HandSkin.noise(V3(u * 9, v * 14, 2))) }, roughness: 0.5), -length / 2 - 0.004)
        add(.generateCone(height: 0.034, radius: 0.0048), Paint.plain(V3(0.62, 0.64, 0.68), roughness: 0.28, metallic: 1), -length - 0.010)
        add(.generateCylinder(height: 0.016, radius: 0.0036), bright, -0.004)
        for (i, c) in [V3(0.92, 0.45, 0.16), V3(0.90, 0.86, 0.76), V3(0.90, 0.86, 0.76)].enumerated() {
            var m = HandMesh(); let n = 12
            for k in 0...n { let t = Float(k) / Float(n), h = 0.0125 * pow(sin(.pi * pow(t, 0.7) * 0.96 + 0.06), 0.7)
                m.positions += [V3(0, 0.0024, -0.022 - 0.075 * (1 - t)), V3(0, 0.0024 + h, -0.022 - 0.075 * (1 - t) + 0.006)]; m.uvs += [SIMD2(t, 0), SIMD2(t, 1)] }
            for k in 0..<UInt32(n) { m.indices += [k * 2, k * 2 + 1, k * 2 + 2, k * 2 + 1, k * 2 + 3, k * 2 + 2] }
            m.normals = m.positions.map { _ in V3(-1, 0, 0) }; m.tangents = m.normals.map(HandMesh.tangent)
            var mat = Paint.plain(c, roughness: 0.9); mat.faceCulling = .none
            let f = ModelEntity(mesh: try SkinnedMesh.make(m, bones: nil), materials: [mat]); f.orientation = simd_quatf(angle: .pi / 2 + Float(i) * 2 * .pi / 3, axis: V3(0, 0, 1)); e.addChild(f)
        }
        return e
    }
}
