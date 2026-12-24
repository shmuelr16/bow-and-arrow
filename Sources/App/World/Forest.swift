import AppKit
import RealityKit
import simd

/// Trees, ferns, rocks, hills and the small things that move between them. All of it is grown in code.
@MainActor final class Forest {
    private var seed: UInt64 = 11
    private func random() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
    private func random(_ a: Float, _ b: Float) -> Float { a + (b - a) * random() }

    private var fireflies: [(entity: Entity, home: V3, phase: Float)] = [], leaves: [(entity: Entity, at: V3, phase: Float)] = []
    private var birds: [(entity: Entity, wings: [Entity], phase: Float)] = [], time: Float = 0

    /// Where the worn path from the player to the target runs.
    static func path(_ z: Float) -> Float { 0.22 * sin(z * 0.55) }

    // MARK: Growing

    private static func look(_ dark: V3, _ light: V3, _ odd: V3) throws -> PhysicallyBasedMaterial {
        // Across: a different tint for every branch. Down: from the shade near the trunk to the lit tips.
        var m = try Paint.material(Paint.image(64, 64) { u, v in simd_mix(dark, simd_mix(light, odd, V3(repeating: u * u)), V3(repeating: pow(v, 1.4))) * (0.85 + 0.3 * abs(sin(u * 37))) }, roughness: 0.95)
        m.specular = .init(floatLiteral: 0.1); return m
    }

    /// A branch as a feather of pointed tufts. `v` runs from the shade to the light.
    private func frond(_ m: inout HandMesh, from a: V3, along d: V3, length l: Float, width w: Float, droop: Float, teeth: Int, shade: ClosedRange<Float>, middle: V3) {
        let side = normalize(cross(d, V3(0, 1, 0.001))), tint = random()
        func spine(_ t: Float) -> V3 { a + d * (l * t) - V3(0, droop * l * t * t, 0) }
        func add(_ p: V3, _ t: Float) { m.positions.append(p); m.uvs.append(SIMD2(tint, shade.lowerBound + (shade.upperBound - shade.lowerBound) * t)); m.normals.append(normalize(normalize(p - middle) + V3(0, 0.7, 0))) }
        for i in 0..<teeth {
            let t0 = Float(i) / Float(teeth), t1 = Float(i + 1) / Float(teeth), wide = w * sin(.pi * min(0.22 + 0.78 * t0, 0.97)) * random(0.8, 1.15)
            for s in [-1, 1] as [Float] {
                let k = UInt32(m.positions.count)
                add(spine(t0), t0); add(spine(t1), t1); add(spine(min(t1 + 0.10, 1.05)) + side * (s * wide) - V3(0, wide * 0.35, 0), min(t1 + 0.25, 1))
                m.indices += [k, k + 1, k + 2, k, k + 2, k + 1]     // Seen from both sides, with the same light.
            }
        }
    }
    private func cone(_ m: inout HandMesh, _ y: Float, _ r: Float, _ h: Float, sides n: Int, shade: Float) {
        let k = UInt32(m.positions.count); m.positions.append(V3(0, y + h, 0)); m.normals.append(V3(0, 1, 0)); m.uvs.append(SIMD2(0.2, shade))
        for i in 0..<n { let a = Float(i) / Float(n) * 2 * .pi; m.positions.append(V3(cos(a) * r, y, sin(a) * r)); m.normals.append(V3(cos(a), 0.2, sin(a))); m.uvs.append(SIMD2(0.2, shade)) }
        for i in 0..<UInt32(n) { m.indices += [k, k + 1 + (i + 1) % UInt32(n), k + 1 + i] }
    }
    private func finish(_ m: inout HandMesh) throws -> MeshResource { m.normals = m.normals.map(normalize); m.tangents = m.normals.map(HandMesh.tangent); return try SkinnedMesh.make(m, bones: nil) }

    private func pine(whorls: Int, branches: Int, teeth: Int, broad: Float) -> HandMesh {
        var m = HandMesh()
        cone(&m, 0.75, 0.55, 6.2, sides: 9, shade: 0)     // Keeps the sky from showing through the middle.
        for i in 0..<whorls {
            let t = Float(i) / Float(whorls - 1), y = 0.85 + t * 5.5, r = (1.75 * pow(1 - t, 0.85) + 0.16)
            for b in 0..<branches {
                let a = (Float(b) + Float(i) * 0.5 + random(-0.25, 0.25)) / Float(branches) * 2 * .pi, d = normalize(V3(cos(a), 0.10 + 0.55 * t, sin(a)))
                frond(&m, from: V3(0, y + random(-0.08, 0.08), 0), along: d, length: r * random(0.82, 1.12), width: (0.10 + r * 0.24) * broad, droop: 0.42 - 0.25 * t, teeth: teeth, shade: 0.05...1, middle: V3(0, y - 0.5, 0))
            }
        }
        return m
    }
    /// A round autumn crown of leaf tufts.
    private func crown() -> HandMesh {
        var m = HandMesh()
        for c in [V3(0, 3.5, 0), V3(0.9, 3.0, 0.3), V3(-0.85, 3.1, -0.2), V3(0.1, 3.0, -0.8), V3(0.1, 4.3, 0.1)] {
            for _ in 0..<62 {
                let z = random(-1, 1), a = random(0, 2 * .pi), q = (1 - z * z).squareRoot(), d = V3(q * cos(a), z, q * sin(a)), r = random(0.55, 1.05)
                frond(&m, from: c + d * r * 0.55, along: normalize(d + V3(random(-0.6, 0.6), random(-0.5, 0.3), random(-0.6, 0.6))), length: 0.62, width: 0.22, droop: 0.3, teeth: 3, shade: 0.1...1, middle: V3(0, 3, 0))
            }
        }
        return m
    }
    private func fern() -> HandMesh {
        var m = HandMesh()
        for b in 0..<11 { let a = (Float(b) + random(-0.3, 0.3)) / 11 * 2 * .pi; frond(&m, from: .zero, along: normalize(V3(cos(a), random(0.8, 1.5), sin(a))), length: random(0.45, 0.7), width: 0.10, droop: 0.75, teeth: 7, shade: 0.1...1, middle: V3(0, -0.4, 0)) }
        return m
    }
    private func rock() -> HandMesh {
        var m = HandMesh(); let n = 12, h = 7, o = random(0, 90)
        for y in 0...h { for x in 0...n {
            let lat = (0.5 - Float(y) / Float(h)) * .pi, lon = Float(x % n) / Float(n) * 2 * .pi, d = V3(cos(lon) * cos(lat), sin(lat), sin(lon) * cos(lat))
            m.positions.append(d * (1 + 0.42 * HandSkin.noise(d * 1.5 + V3(repeating: o)) + 0.12 * HandSkin.noise(d * 4 + V3(repeating: o))) * V3(1, 0.62, 0.85)); m.uvs.append(SIMD2(Float(x) / Float(n), Float(y) / Float(h)))
        } }
        for y in 0..<UInt32(h) { for x in 0..<UInt32(n) { let a = y * UInt32(n + 1) + x, b = a + 1, c = a + UInt32(n + 1), d = c + 1; m.indices += [a, b, c, b, d, c] } }
        m.smooth(); return m
    }
    private func trunk() -> HandMesh {
        var m = HandMesh(); let n = 9
        for i in 0...n { let a = Float(i) / Float(n) * 2 * .pi, d = V3(cos(a), 0, sin(a)); m.positions += [d * 0.17, d * 0.03 + V3(0, 5, 0)]; m.normals += [d, d]; m.uvs += [SIMD2(Float(i) / Float(n), 1), SIMD2(Float(i) / Float(n), 0)]
            if i < n { let k = UInt32(i * 2); m.indices += [k, k + 1, k + 2, k + 2, k + 1, k + 3] } }
        return m
    }
    /// Everything with the same material is one mesh. That's far cheaper to draw than hundreds of small ones.
    private struct Batch { var mesh = HandMesh(), material: PhysicallyBasedMaterial, shadow = false }
    private var batches: [String: Batch] = [:]
    private func put(_ m: HandMesh, _ batch: String, at p: V3, scale: V3, turn a: Float) {
        let q = simd_quatf(angle: a, axis: V3(0, 1, 0)), k = UInt32(batches[batch]!.mesh.positions.count)
        batches[batch]!.mesh.positions += m.positions.map { q.act($0 * scale) + p }
        batches[batch]!.mesh.normals += m.normals.map { q.act($0 / scale) }
        batches[batch]!.mesh.uvs += m.uvs; batches[batch]!.mesh.indices += m.indices.map { $0 + k }
    }

    /// Far hills as one long band around the range, warmer toward the sun.
    private func hills(_ r: Float, height: Float, _ far: V3, _ sunny: V3, _ o: Float) throws -> Entity {
        var m = HandMesh(); let n = 240
        for i in 0...n {
            let u = Float(i) / Float(n), a = (u - 0.5) * 2 * .pi, d = V3(sin(a), 0, -cos(a)), h = height * (0.55 + 0.35 * HandSkin.noise(d * 2.6 + V3(repeating: o)) + 0.16 * HandSkin.noise(d * 9 + V3(repeating: o)) + 0.05 * HandSkin.noise(d * 60))
            for (y, v) in [(h, Float(0)), (Float(-3), Float(1))] { m.positions.append(d * r + V3(0, y, 0)); m.normals.append(-d); m.uvs.append(SIMD2(u, v)) }
            if i < n { let k = UInt32(i * 2); m.indices += [k, k + 1, k + 2, k + 2, k + 1, k + 3] }
        }
        m.tangents = m.normals.map(HandMesh.tangent)
        let picture = Paint.image(256, 16) { u, v in
            let a = (u - 0.5) * 2 * Float.pi, s = max(dot(V3(sin(a), 0, -cos(a)), normalize(V3(Sky.sunDirection.x, 0, Sky.sunDirection.z))), 0)
            return simd_mix(far, sunny, V3(repeating: pow(s, 6))) * (1 + 0.12 * v)
        }
        var look = UnlitMaterial(applyPostProcessToneMap: false); look.color = .init(tint: .white, texture: .init(try TextureResource(image: picture, options: .init(semantic: .color)))); look.faceCulling = .none
        return ModelEntity(mesh: try SkinnedMesh.make(m, bones: nil), materials: [look])
    }

    // MARK: Planting

    func plant(into root: Entity) throws {
        root.addChild(try hills(98, height: 13, V3(0.30, 0.21, 0.27), V3(0.62, 0.36, 0.27), 3)); root.addChild(try hills(140, height: 27, V3(0.44, 0.30, 0.37), V3(0.86, 0.53, 0.36), 8))

        let bark = try Paint.material(Paint.image(128, 256) { u, v in
            let bend = 3 * HandSkin.noise(V3(u * 6, v * 9, 1)), ridge = abs(sin(u * 40 + bend)), fine = HandSkin.noise(V3(u * 40, v * 20, 4))
            return V3(0.27, 0.19, 0.14) * (0.65 + 0.35 * ridge + 0.2 * fine)
        }, roughness: 0.95)
        let near = (0..<3).map { _ in pine(whorls: 16, branches: 11, teeth: 4, broad: 1.15) }, distant = (0..<2).map { _ in pine(whorls: 11, branches: 8, teeth: 2, broad: 1.7) }, pole = trunk()
        batches["bark"] = Batch(material: bark); batches["bark close"] = Batch(material: bark, shadow: true)
        batches["pine0"] = Batch(material: try Self.look(V3(0.045, 0.065, 0.035), V3(0.23, 0.31, 0.14), V3(0.36, 0.35, 0.15))); batches["pine close"] = Batch(material: batches["pine0"]!.material, shadow: true)
        batches["pine1"] = Batch(material: try Self.look(V3(0.09, 0.095, 0.07), V3(0.26, 0.28, 0.17), V3(0.36, 0.31, 0.19)))
        batches["pine2"] = Batch(material: try Self.look(V3(0.22, 0.165, 0.155), V3(0.37, 0.29, 0.24), V3(0.44, 0.33, 0.25)))
        func grow(_ p: V3, _ band: Int, _ s: Float, close: Bool = false) {
            let size = V3(s, s * random(0.9, 1.2), s), a = random(0, 6.28)
            put(band == 0 ? near[Int(random() * 2.99)] : distant[Int(random() * 1.99)], close ? "pine close" : "pine\(band)", at: p, scale: size, turn: a); put(pole, close ? "bark close" : "bark", at: p, scale: size, turn: a)
        }
        for i in 0..<114 {
            let band = i % 3, far = Float([19, 30, 46][band]) + random(0, 9), side = random(-1.15, 1.15)
            grow(V3(sin(side) * far, 0, -cos(side) * far), band, random(0.8, 1.5) + Float(band) * 0.15)
        }
        for (x, z, s) in [(-10.2, -12.0, 1.25), (10.6, -11.6, 1.4), (-8.6, -6.8, 1.1), (9.0, -6.2, 1.2)] as [(Float, Float, Float)] { grow(V3(x, 0, z), 0, s, close: true) }

        let round = (0..<2).map { _ in crown() }, autumn = [try Self.look(V3(0.22, 0.09, 0.03), V3(0.80, 0.42, 0.10), V3(0.88, 0.60, 0.16)), try Self.look(V3(0.18, 0.05, 0.03), V3(0.66, 0.22, 0.08), V3(0.82, 0.38, 0.10))]
        batches["gold"] = Batch(material: autumn[0]); batches["red"] = Batch(material: autumn[1])
        for (i, (x, z)) in ([(-6.4, -18.5), (7.4, -19.5), (2.6, -23), (-13.5, -17.5), (14.5, -18), (-2.4, -27), (11, -26), (-10, -27)] as [(Float, Float)]).enumerated() {
            let s = random(0.95, 1.35); put(round[i % 2], i % 3 == 1 ? "red" : "gold", at: V3(x, 0, z), scale: V3(repeating: s), turn: random(0, 6.28)); put(pole, "bark", at: V3(x, 0, z), scale: V3(0.9, 0.85, 0.9) * s, turn: 0)
        }

        let ferns = (0..<2).map { _ in fern() }; batches["fern"] = Batch(material: try Self.look(V3(0.07, 0.10, 0.03), V3(0.33, 0.40, 0.13), V3(0.55, 0.42, 0.14)))
        for i in 0..<46 { let s: Float = i % 2 == 0 ? -1 : 1, z = random(-17.5, -4.5); put(ferns[Int(random() * 1.99)], "fern", at: V3(s * (random(4.4, 6) + -z * random(0, 0.5)), 0, z), scale: V3(repeating: random(0.7, 1.25)), turn: random(0, 6.28)) }

        batches["rock"] = Batch(material: try Paint.material(Paint.image(256, 128) { u, v in
            let a = u * 2 * Float.pi, g = HandSkin.noise(V3(cos(a) * 5, v * 9, sin(a) * 5)) * 0.5 + HandSkin.noise(V3(cos(a) * 22, v * 40, sin(a) * 22)) * 0.3
            return simd_mix(V3(0.36, 0.33, 0.31) * (1 + 0.5 * g), V3(0.22, 0.27, 0.10), V3(repeating: HandSurface.ramp(0.25, 0.75, g + 0.8 * (0.62 - v))))
        }, roughness: 0.95), shadow: true); let rocks = (0..<3).map { _ in rock() }
        for (x, z, s) in [(-5.6, -8.2, 0.55), (-6.2, -7.8, 0.30), (5.9, -9.0, 0.62), (6.7, -8.6, 0.33), (-3.0, -14.2, 0.30), (3.3, -13.6, 0.42), (-7.6, -12.6, 0.8), (8.0, -13.4, 0.7), (4.9, -5.4, 0.22), (-4.6, -5.0, 0.18)] as [(Float, Float, Float)] {
            put(rocks[Int(random() * 2.99)], "rock", at: V3(x, s * 0.22, z), scale: V3(repeating: s), turn: random(0, 6.28))
        }
        for b in batches.values {
            var m = b.mesh; let e = ModelEntity(mesh: try finish(&m), materials: [b.material]); e.components.set(DynamicLightShadowComponent(castsShadow: b.shadow)); root.addChild(e)
        }
        batches = [:]

        // A fallen trunk with mushrooms.
        let log = ModelEntity(mesh: .generateCylinder(height: 2.6, radius: 0.24), materials: [bark]); log.position = V3(5.6, 0.2, -11.4); log.orientation = simd_quatf(angle: 0.35, axis: V3(0, 1, 0)) * simd_quatf(angle: .pi / 2, axis: V3(0, 0, 1)); root.addChild(log)
        let cut = Paint.plain(V3(0.56, 0.40, 0.25)); for s in [-1, 1] as [Float] { let e = ModelEntity(mesh: .generateCylinder(height: 0.01, radius: 0.215), materials: [cut]); e.position.y = s * 1.3; log.addChild(e) }
        let cap = Paint.plain(V3(0.66, 0.16, 0.09), roughness: 0.45), stem = Paint.plain(V3(0.85, 0.78, 0.66))
        for i in 0..<7 {
            let e = Entity(), s = random(0.7, 1.5), c = ModelEntity(mesh: .generateSphere(radius: 0.06), materials: [cap]), b = ModelEntity(mesh: .generateCylinder(height: 0.10, radius: 0.016), materials: [stem])
            c.scale = V3(1, 0.6, 1); c.position.y = 0.10; b.position.y = 0.05; e.addChild(c); e.addChild(b); e.position = V3(4.4 + Float(i) * 0.24, 0, -10.9 + random(-0.25, 0.1)); e.scale = V3(repeating: s); root.addChild(e)
        }

        // Fallen leaves, all in one mesh.
        var litter = HandMesh()
        for _ in 0..<700 {
            let z = random(-17, -1.8), x = random(-1, 1) * (2.5 - z * 0.75), a = random(0, 6.28), s = random(0.02, 0.045), u = V3(cos(a), random(-0.3, 0.3), sin(a)) * s, w = V3(-sin(a), random(-0.3, 0.3), cos(a)) * s * 0.55, p = V3(x, 0.018, z), k = UInt32(litter.positions.count), t = random()
            litter.positions += [p - u, p + w, p + u, p - w]; litter.uvs += Array(repeating: SIMD2(t, 0.8), count: 4); litter.normals += Array(repeating: V3(0, 1, 0), count: 4); litter.indices += [k, k + 1, k + 2, k, k + 2, k + 3, k, k + 2, k + 1, k, k + 3, k + 2]
        }
        root.addChild(ModelEntity(mesh: try finish(&litter), materials: [autumn[0]]))
        try wake(root, leaf: autumn[1])
    }

    // MARK: Things that move

    private func wake(_ root: Entity, leaf: PhysicallyBasedMaterial) throws {
        var glow = UnlitMaterial(applyPostProcessToneMap: false); glow.color = .init(tint: NSColor(srgbRed: 1, green: 0.90, blue: 0.45, alpha: 1))
        let dot = MeshResource.generateSphere(radius: 0.013)
        for _ in 0..<22 { let z = random(-14, -4), s: Float = random() < 0.5 ? -1 : 1, e = ModelEntity(mesh: dot, materials: [glow]); root.addChild(e); fireflies.append((e, V3(s * random(1.6, 6.5), random(0.4, 1.7), z), random(0, 40))) }
        var m = HandMesh(); m.positions = [V3(-0.04, 0, 0), V3(0, 0, 0.022), V3(0.04, 0, 0), V3(0, 0, -0.022)]; m.uvs = Array(repeating: SIMD2(0.6, 0.9), count: 4); m.normals = Array(repeating: V3(0, 1, 0), count: 4); m.indices = [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2]
        let shape = try finish(&m)
        for _ in 0..<12 { let e = ModelEntity(mesh: shape, materials: [leaf]); root.addChild(e); leaves.append((e, V3(random(-6, 6), random(0, 5), random(-15, -5)), random(0, 6))) }
        var wing = HandMesh(); wing.positions = [V3(0, 0, -0.10), V3(0, 0, 0.10), V3(0.55, 0.05, 0.12)]; wing.uvs = Array(repeating: .zero, count: 3); wing.normals = Array(repeating: V3(0, 1, 0), count: 3); wing.indices = [0, 1, 2]
        let feather = try finish(&wing); var dark = UnlitMaterial(applyPostProcessToneMap: false); dark.color = .init(tint: NSColor(srgbRed: 0.20, green: 0.13, blue: 0.17, alpha: 1)); dark.faceCulling = .none
        for i in 0..<7 {
            let e = Entity(), wings = (0..<2).map { _ in ModelEntity(mesh: feather, materials: [dark]) }; wings.forEach { e.addChild($0) }; root.addChild(e)
            e.position = V3(Float((i + 1) / 2) * (i % 2 == 0 ? 1.5 : -1.5), random(-0.3, 0.3), Float((i + 1) / 2) * 1.4); birds.append((e, wings, random(0, 6)))
        }
        birds.forEach { $0.entity.scale = V3(repeating: 1.3) }; flock = birds.map { $0.entity.position }
        update(0)
    }
    private var flock: [V3] = []

    func update(_ dt: Float) {
        time += dt
        for f in fireflies {
            let t = time * 0.35 + f.phase; f.entity.position = f.home + V3(sin(t) * 0.6 + sin(t * 2.3) * 0.2, sin(t * 1.7) * 0.25, cos(t * 1.2) * 0.5)
            f.entity.scale = V3(repeating: 0.15 + 1.1 * max(sin(time * 1.3 + f.phase * 3), 0))
        }
        for i in leaves.indices {
            leaves[i].at += V3(0.22 + 0.25 * sin(time * 1.1 + leaves[i].phase), -0.34, 0) * dt
            if leaves[i].at.y < 0.02 { leaves[i].at = V3(random(-7, 5), random(3.5, 6), random(-15, -5)) }
            let t = time * 1.6 + leaves[i].phase; leaves[i].entity.position = leaves[i].at; leaves[i].entity.orientation = simd_quatf(angle: t, axis: V3(0, 1, 0)) * simd_quatf(angle: sin(t * 1.4) * 0.9, axis: V3(1, 0, 0))
        }
        // The birds cross the sky from right to left, then after a while come again.
        let way = 62 - (time * 3.2).truncatingRemainder(dividingBy: 230), turn = simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0))
        for (i, b) in birds.enumerated() {
            b.entity.isEnabled = way > -70; guard b.entity.isEnabled else { continue }
            b.entity.position = V3(way, 21 + 1.5 * sin(time * 0.2), -62) + turn.act(flock[i]); b.entity.orientation = turn
            let flap = sin(time * 7 + b.phase) * 0.55 * max(sin(time * 0.5 + b.phase), 0.15)
            b.wings[0].orientation = simd_quatf(angle: flap + 0.12, axis: V3(0, 0, 1)); b.wings[1].orientation = simd_quatf(angle: .pi, axis: V3(0, 1, 0)) * simd_quatf(angle: flap + 0.12, axis: V3(0, 0, 1))
        }
    }
}
