import AppKit
import RealityKit
import simd

/// Ground, grass and sky.
@MainActor enum Scenery {
    static func build(into root: Entity) throws {
        // Noise that repeats at the edges, by walking on a torus.
        @Sendable func color(_ u: Float, _ v: Float) -> V3 {
            func n(_ k: Float) -> Float { let a = u * 2 * Float.pi, b = v * 2 * Float.pi; return HandSkin.noise(V3(cos(a) * k + 7, sin(a) * k + cos(b) * k, sin(b) * k + 3)) }
            let g = n(4) * 0.5 + n(17) * 0.3 + n(60) * 0.35
            return simd_mix(V3(0.27, 0.32, 0.12), V3(0.49, 0.40, 0.20), V3(repeating: HandSurface.ramp(-0.3, 0.7, g))) * (0.85 + 0.35 * n(120))
        }
        let tile: Float = 200 / 60
        root.addChild(ModelEntity(mesh: .generatePlane(width: 200, depth: 200), materials: [try Paint.material(Paint.image(1024, 1024, color), roughness: 0.95, repeats: 60)]))
        // The worn path. Its edges have the same grass as the ground around it.
        let wide: Float = 4, long: Float = 12
        let path = Paint.image(640, 1920) { u, v in
            let x = (u - 0.5) * wide, z = (v - 0.5) * long - 5, a = (x + 100) / tile, b = (z + 100) / tile, grass = color(a - a.rounded(.down), b - b.rounded(.down))
            let off = abs(x - Forest.path(z)) + 0.20 * HandSkin.noise(V3(x * 3, z * 3, 5)) + 0.08 * HandSkin.noise(V3(x * 14, z * 14, 8)), ends = HandSurface.ramp(-10.9, -9.2, z) * (1 - HandSurface.ramp(0, 0.9, z))
            let dirt = V3(0.44, 0.31, 0.20) * (0.92 + 0.16 * HandSkin.noise(V3(x * 22, z * 22, 1)) + 0.22 * HandSkin.noise(V3(x * 75, z * 75, 3)) + 0.16 * HandSkin.noise(V3(x * 5, z * 5, 2)))
            return simd_mix(grass, dirt, V3(repeating: (1 - HandSurface.ramp(0.28, 0.72, off)) * ends * 0.88))
        }
        let strip = ModelEntity(mesh: .generatePlane(width: wide, depth: long), materials: [try Paint.material(path, roughness: 0.95)]); strip.position = V3(0, 0.004, -5); root.addChild(strip)

        var seed: UInt64 = 11
        func random() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
        var blades = HandMesh()
        for _ in 0..<1500 {
            // Grass grows in tufts, and hardly at all on the path.
            let cz = -1.4 - 14 * pow(random(), 1.25), cx = (random() - 0.5) * (4 + -cz * 1.8), tint = random(), tall = 0.6 + 0.8 * random()
            if abs(cx - Forest.path(cz)) < 0.55, cz > -9.6 { continue }
            for _ in 0..<6 {
                let z = cz + (random() - 0.5) * 0.14, x = cx + (random() - 0.5) * 0.14, h = (0.05 + 0.10 * random()) * tall, a = random() * .pi, w = V3(cos(a), 0, sin(a)) * 0.0045, lean = V3(random() - 0.5, 0, random() - 0.5) * 0.11
                let k = UInt32(blades.positions.count), p = V3(x, 0, z)
                blades.positions += [p - w, p + w, p + lean + V3(0, h, 0)]; blades.uvs += [SIMD2(tint, 0), SIMD2(tint, 0), SIMD2(tint, 1)]; blades.indices += [k, k + 1, k + 2, k, k + 2, k + 1]
            }
        }
        blades.normals = blades.positions.map { _ in V3(0, 1, 0) }; blades.tangents = blades.normals.map(HandMesh.tangent)
        var green = try Paint.material(Paint.image(32, 64) { u, v in simd_mix(V3(0.15, 0.17, 0.06), simd_mix(V3(0.40, 0.47, 0.16), V3(0.70, 0.56, 0.26), V3(repeating: u)), V3(repeating: v)) }, roughness: 0.9); green.specular = .init(floatLiteral: 0.1)
        root.addChild(ModelEntity(mesh: try SkinnedMesh.make(blades, bones: nil), materials: [green]))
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
}
