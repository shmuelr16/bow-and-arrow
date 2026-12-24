import AppKit
import RealityKit
import simd

/// The things on the range that can be hit, and what holds them up.
@MainActor enum Props {
    static let balloonColors = [V3(0.86, 0.20, 0.17), V3(0.95, 0.62, 0.12), V3(0.16, 0.50, 0.70), V3(0.45, 0.62, 0.20), V3(0.62, 0.26, 0.55)]
    private static var wood = Paint.plain(V3(0.34, 0.215, 0.125), roughness: 0.8)
    private static let rope = Paint.plain(V3(0.66, 0.54, 0.36), roughness: 0.95)
    private static var face: PhysicallyBasedMaterial?
    private static let ball = MeshResource.generateSphere(radius: 1)

    static func make(_ m: Mark) throws -> Entity {
        let e: Entity
        switch m.kind {
        case .balloon: e = balloon(m)
        case .round:
            e = Entity(); let disc = try self.disc(); disc.scale = V3(repeating: m.radius / Flight.targetRadius); e.addChild(disc)
            if !stands(m) { for x in [-0.6, 0.6] as [Float] { e.addChild(rod(V3(x * m.radius, m.radius * 0.75, -0.08), V3(x * m.radius, beamHeight(m) - m.home.y, -0.08), 0.012, rope)) } }
        }
        return e
    }
    /// A still target of full size has its own stand. The others hang from a beam.
    private static func stands(_ m: Mark) -> Bool { !m.moves && m.radius == Flight.targetRadius && m.home.y == 1.55 }
    private static func beamHeight(_ m: Mark) -> Float { m.home.y + m.radius + 0.65 }

    static func support(_ m: Mark) -> Entity? {
        guard m.kind == .round else { return nil }
        let e = Entity(); e.position = V3(m.home.x, 0, m.home.z)
        if stands(m) {
            e.addChild(model("TargetStand"))
        } else {
            let half = m.swing.x + m.radius + 0.35, top = beamHeight(m)
            for x in [-half, half] { e.addChild(beam(V3(x, 0, -0.08), V3(x, top + 0.12, -0.08), V3(0.11, 0, 0.11))); e.addChild(beam(V3(x - (x < 0 ? -0.5 : 0.5), top, -0.08), V3(x, top - 0.5, -0.08), V3(0.06, 0, 0.06))) }
            e.addChild(beam(V3(-half - 0.2, top, -0.08), V3(half + 0.2, top, -0.08), V3(0.10, 0, 0.10)))
        }
        return e
    }

    private static func beam(_ a: V3, _ b: V3, _ size: V3) -> Entity {
        let e = ModelEntity(mesh: .generateBox(size: V3(size.x, distance(a, b), size.z), cornerRadius: 0.008), materials: [wood])
        e.position = (a + b) / 2; e.orientation = simd_quatf(from: V3(0, 1, 0), to: normalize(b - a)); return e
    }
    private static func rod(_ a: V3, _ b: V3, _ r: Float, _ m: PhysicallyBasedMaterial) -> Entity {
        let e = ModelEntity(mesh: .generateCylinder(height: distance(a, b), radius: r), materials: [m])
        e.position = (a + b) / 2; e.orientation = simd_quatf(from: V3(0, 1, 0), to: normalize(b - a)); return e
    }

    /// The crafted models, made in 3D Builds. Every mesh inside has one material, named after what it's made of.
    private static var models: [String: Entity] = [:]

    static func load() async throws {
        guard models.isEmpty else { return }
        let grain = Paint.image(512, 512) { u, v in
            func n(_ x: Float, _ y: Float) -> Float { let a = u * 2 * Float.pi, b = v * 2 * Float.pi; return HandSkin.noise(V3(cos(a) * x + sin(b) * y, sin(a) * x + 5, cos(b) * y + 9)) }
            let lines = 0.5 + 0.5 * sin(u * 2 * .pi * 34 + 5 * n(2, 1.2)), k = simd_clamp(0.45 + 0.28 * lines + 0.30 * n(26, 2) + 0.16 * n(3, 1), 0, 1)
            return simd_mix(V3(0.23, 0.14, 0.08), V3(0.56, 0.38, 0.23), V3(repeating: k))
        }
        let twist = Paint.image(256, 256) { u, v in V3(0.72, 0.58, 0.38) * (0.62 + 0.38 * abs(sin((u + v) * .pi * 24))) }
        let coils = Paint.image(512, 512) { u, v in V3(0.74, 0.57, 0.30) * (0.72 + 0.28 * abs(sin(v * .pi * 16)) + 0.12 * HandSkin.noise(V3(u * 180, v * 60, 2))) }
        let wood = try Paint.material(grain, roughness: 0.85), rope = try Paint.material(twist, roughness: 0.95), straw = try Paint.material(coils, roughness: 0.95)
        self.wood = wood; self.wood.textureCoordinateTransform = .init(scale: SIMD2(0.12, 2))
        var rails = wood; rails.textureCoordinateTransform = .init(scale: SIMD2(1, 1), rotation: .pi / 2)
        var glass = Paint.plain(V3(1, 0.80, 0.45), roughness: 0.2); glass.emissiveColor = .init(color: NSColor(srgbRed: 1, green: 0.62, blue: 0.22, alpha: 1)); glass.emissiveIntensity = 1.6; glass.blending = .transparent(opacity: 0.55)
        var wax = Paint.plain(V3(1, 0.86, 0.62), roughness: 0.6); wax.emissiveColor = glass.emissiveColor; wax.emissiveIntensity = 1.2
        let looks = ["Wood": wood, "Board": wood, "Rope": rope, "Straw": straw, "Iron": Paint.plain(V3(0.13, 0.12, 0.12), roughness: 0.5, metallic: 0.8), "Glass": glass, "Wax": wax]
        for name in ["Target", "TargetStand", "Fence", "Signpost", "Lantern"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "usdz") else { throw CocoaError(.fileNoSuchFile) }
            let e = try await Entity(contentsOf: url)
            dress(e, "", name == "Fence" ? looks.merging(["Wood": rails, "Board": rails]) { $1 } : looks); models[name] = e
        }
    }
    private static func dress(_ e: Entity, _ parent: String, _ looks: [String: PhysicallyBasedMaterial]) {
        let name = looks.keys.first { e.name.hasPrefix($0) } ?? parent
        if var m = e.components[ModelComponent.self], let look = looks[name] { m.materials = m.materials.map { _ in look }; e.components.set(m) }
        for c in e.children { dress(c, name, looks) }
    }
    static func model(_ name: String, at p: V3 = .zero, turned a: Float = 0) -> Entity {
        let e = Entity(); if let m = models[name] { e.addChild(m.clone(recursive: true)) }
        e.position = p; e.orientation = simd_quatf(angle: a, axis: V3(0, 1, 0)); return e
    }

    /// What stands around the range. Nothing here is in the way of a target.
    static func surroundings(into root: Entity) {
        for x in [4, 6, 8, 10, 12] as [Float] { for side in [-1, 1] as [Float] { root.addChild(model("Fence", at: V3(side * x, 0, -15.5))) } }
        for side in [-1, 1] as [Float] {
            let e = model("Lantern", at: V3(side * 3.7, 0, -7.2), turned: side > 0 ? .pi : 0); root.addChild(e)
            let glow = PointLight(); glow.light.color = NSColor(srgbRed: 1, green: 0.66, blue: 0.32, alpha: 1); glow.light.intensity = 9000; glow.light.attenuationRadius = 5
            glow.position = V3(0.44, 1.70, 0); e.addChild(glow)
        }
        let post = model("Signpost", at: V3(-3.7, 0, -11), turned: 0.3); root.addChild(post)
        let words = ModelEntity(mesh: .generateText("FOREST\nRANGE", extrusionDepth: 0.004, font: .systemFont(ofSize: 0.125, weight: .heavy), alignment: .center), materials: [Paint.plain(V3(0.93, 0.84, 0.64), roughness: 0.8)])
        let c = words.visualBounds(relativeTo: words).center; words.position = V3(-c.x, 1.56 - c.y, 0.096); post.addChild(words)
    }

    /// The straw disc with its painted rings. The middle of the face is the origin.
    private static func disc() throws -> Entity {
        let r = Flight.targetRadius
        if face == nil {
            face = try Paint.material(Paint.image(1024, 1024) { u, v in
                let d = length(SIMD2(u - 0.5, v - 0.5)) * 2, ring = min(Int(d * 10), 9)
                var k = [V3(0.93, 0.74, 0.22), V3(0.76, 0.20, 0.16), V3(0.20, 0.42, 0.62), V3(0.12, 0.12, 0.13), V3(0.90, 0.87, 0.80)][ring / 2]
                if abs(d * 10 - (d * 10).rounded()) < 0.035 { k = ring / 2 == 3 ? V3(0.7, 0.7, 0.68) : k * 0.45 }
                return k * (0.95 + 0.05 * HandSkin.noise(V3(u * 160, v * 160, 1)))
            }, roughness: 0.85)
        }
        let e = model("Target"), front = ModelEntity(mesh: .generatePlane(width: r * 2, height: r * 2, cornerRadius: r), materials: [face!]); front.position.z = 0.003; e.addChild(front)
        return e
    }

    private static func balloon(_ m: Mark) -> Entity {
        let c = balloonColors[m.tint % balloonColors.count], e = Entity()
        var skin = Paint.plain(c, roughness: 0.28); skin.clearcoat = .init(floatLiteral: 0.7); skin.emissiveColor = .init(color: NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)); skin.emissiveIntensity = 0.12
        let body = ModelEntity(mesh: ball, materials: [skin]); body.scale = V3(m.radius * 0.92, m.radius * 1.12, m.radius * 0.92); e.addChild(body)
        let knot = ModelEntity(mesh: .generateCone(height: 0.05, radius: 0.03), materials: [skin]); knot.position.y = -m.radius * 1.12 - 0.015; e.addChild(knot)
        e.addChild(rod(V3(0, -m.radius * 1.15, 0), V3(0.03, -m.radius * 1.15 - 0.6, 0), 0.004, rope))
        return e
    }

    /// Scraps of a popped balloon.
    static func scraps(_ m: Mark) -> [Entity] {
        let look = Paint.plain(balloonColors[m.tint % balloonColors.count], roughness: 0.4)
        return (0..<12).map { i in let s: Float = 0.03 + 0.012 * Float(i % 4); return ModelEntity(mesh: .generateBox(size: V3(s, s * 1.4, 0.003)), materials: [look]) }
    }
}
