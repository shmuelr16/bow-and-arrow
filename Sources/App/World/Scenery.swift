import AppKit
import RealityKit
import simd

/// Ground, trees and a target. The full forest and the crafted props come in stage 3.
@MainActor enum Scenery {
    static func build(into root: Entity) throws {
        let grass = Paint.image(1024, 1024) { u, v in
            // Noise that repeats at the edges, by walking on a torus.
            func n(_ k: Float) -> Float { let a = u * 2 * Float.pi, b = v * 2 * Float.pi; return HandSkin.noise(V3(cos(a) * k + 7, sin(a) * k + cos(b) * k, sin(b) * k + 3)) }
            let g = n(4) * 0.5 + n(17) * 0.3 + n(60) * 0.35
            return simd_mix(V3(0.30, 0.33, 0.13), V3(0.50, 0.40, 0.21), V3(repeating: HandSurface.ramp(-0.3, 0.7, g))) * (0.85 + 0.35 * n(120))
        }
        let ground = ModelEntity(mesh: .generatePlane(width: 200, depth: 200), materials: [try Paint.material(grass, roughness: 0.95, repeats: 60)]); root.addChild(ground)

        var seed: UInt64 = 11
        func random() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        var blades = HandMesh()
        for _ in 0..<5200 {
            let z = -1.6 - 13 * pow(random(), 1.3), x = (random() - 0.5) * (4 + -z * 1.7), h = 0.05 + 0.11 * random(), a = random() * .pi, w = V3(cos(a), 0, sin(a)) * 0.004, lean = V3(random() - 0.5, 0, random() - 0.5) * 0.09
            let k = UInt32(blades.positions.count), p = V3(x, 0, z)
            blades.positions += [p - w, p + w, p + lean + V3(0, h, 0)]; blades.uvs += [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0.5, 1)]; blades.indices += [k, k + 1, k + 2]
        }
        blades.normals = blades.positions.map { _ in V3(0, 1, 0) }; blades.tangents = blades.normals.map(HandMesh.tangent)
        var green = try Paint.material(Paint.image(4, 64) { _, v in simd_mix(V3(0.52, 0.48, 0.20), V3(0.16, 0.20, 0.07), V3(repeating: v)) }, roughness: 0.9); green.faceCulling = .none
        root.addChild(ModelEntity(mesh: try SkinnedMesh.make(blades, bones: nil), materials: [green]))

        let pine = try SkinnedMesh.make(tree(&seed), bones: nil), looks = [V3(0.15, 0.225, 0.125), V3(0.23, 0.235, 0.17), V3(0.38, 0.28, 0.25)].map { c -> PhysicallyBasedMaterial in var m = Paint.plain(c, roughness: 0.95); m.faceCulling = .none; return m }
        for i in 0..<120 {
            let band = i % 3, far = Float([19, 30, 46][band]) + random() * 9, side = (random() - 0.5) * 2.5
            let t = ModelEntity(mesh: pine, materials: [looks[band]]), s = 0.8 + random() * 0.7 + Float(band) * 0.15
            t.position = V3(sin(side) * far, 0, -cos(side) * far); t.scale = V3(s, s * (0.9 + random() * 0.35), s); t.orientation = simd_quatf(angle: random() * 6.28, axis: V3(0, 1, 0)); root.addChild(t)
        }
        try target(into: root)
    }

    /// The painted sky on the inside of a ball that moves with the player's eyes but doesn't turn.
    static func sky(_ image: CGImage, around head: Entity) throws {
        var m = HandMesh(); let n = 64, h = 32, r: Float = 200
        for y in 0...h { for x in 0...n {
            let lat = (0.5 - Float(y) / Float(h)) * .pi, lon = (Float(x) / Float(n) - 0.5) * 2 * .pi
            let d = V3(sin(lon) * cos(lat), sin(lat), -cos(lon) * cos(lat)); m.positions.append(d * r); m.normals.append(-d); m.uvs.append(SIMD2(Float(x) / Float(n), Float(y) / Float(h)))
        } }
        for y in 0..<UInt32(h) { for x in 0..<UInt32(n) { let a = y * UInt32(n + 1) + x, b = a + 1, c = a + UInt32(n + 1), d = c + 1; m.indices += [a, b, c, b, d, c] } }
        m.tangents = m.normals.map(HandMesh.tangent)
        var look = UnlitMaterial(applyPostProcessToneMap: false); look.color = .init(tint: .white, texture: .init(try TextureResource(image: image, options: .init(semantic: .color)))); look.faceCulling = .none
        let ball = ModelEntity(mesh: try SkinnedMesh.make(m, bones: nil), materials: [look]); ball.position = World.eye; head.parent?.addChild(ball)
    }

    private static func tree(_ seed: inout UInt64) -> HandMesh {
        var m = HandMesh(); let n = 22
        func cone(_ y: Float, _ r: Float, _ h: Float, _ jag: Float) {
            let k = UInt32(m.positions.count); m.positions.append(V3(0, y + h, 0)); m.uvs.append(.zero)
            for i in 0..<n { let a = Float(i) / Float(n) * 2 * .pi, q = r * (i % 2 == 0 ? 1 : 1 - jag) * (1 + 0.12 * sin(Float(i) * 2.7 + y * 5)); m.positions.append(V3(cos(a) * q, y - (i % 2 == 0 ? jag * 0.35 : 0), sin(a) * q)); m.uvs.append(.zero) }
            for i in 0..<UInt32(n) { m.indices += [k, k + 1 + (i + 1) % UInt32(n), k + 1 + i] }
        }
        cone(0, 0.16, 5, 0)
        for i in 0..<9 { let t = Float(i) / 8; cone(0.9 + t * 5.0, 1.65 * (1 - t) + 0.28, 1.35 - t * 0.35, 0.34) }
        m.smooth(); return m
    }

    /// A plain stand-in. The crafted target made with 3D Builds replaces it.
    private static func target(into root: Entity) throws {
        let c = World.target, r = Flight.targetRadius
        let face = Paint.image(1024, 1024) { u, v in
            let d = length(SIMD2(u - 0.5, v - 0.5)) * 2, ring = min(Int(d * 10), 9)
            var k = [V3(0.93, 0.74, 0.22), V3(0.76, 0.20, 0.16), V3(0.20, 0.42, 0.62), V3(0.12, 0.12, 0.13), V3(0.90, 0.87, 0.80)][ring / 2]
            if abs(d * 10 - (d * 10).rounded()) < 0.035 { k = ring / 2 == 3 ? V3(0.7, 0.7, 0.68) : k * 0.45 }
            return k * (0.95 + 0.05 * HandSkin.noise(V3(u * 160, v * 160, 1)))
        }
        let front = ModelEntity(mesh: .generatePlane(width: r * 2, height: r * 2, cornerRadius: r), materials: [try Paint.material(face, roughness: 0.85)]); front.position = c + V3(0, 0, 0.002); root.addChild(front)
        let straw = ModelEntity(mesh: .generateCylinder(height: 0.16, radius: r + 0.03), materials: [Paint.plain(V3(0.62, 0.47, 0.25), roughness: 0.95)]); straw.orientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0)); straw.position = c - V3(0, 0, 0.081); root.addChild(straw)
        let wood = Paint.plain(V3(0.34, 0.215, 0.125), roughness: 0.8)
        for (x, z) in [(Float(-0.62), Float(-0.20)), (0.62, -0.20), (0, -1.0)] {
            let foot = V3(x * 1.35, 0, c.z + z), top = V3(x * 0.25, c.y + 0.95, c.z - 0.22), leg = ModelEntity(mesh: .generateBox(size: V3(0.075, distance(foot, top), 0.055), cornerRadius: 0.008), materials: [wood])
            leg.position = (foot + top) / 2; leg.orientation = simd_quatf(from: V3(0, 1, 0), to: normalize(top - foot)); root.addChild(leg)
        }
    }
}
