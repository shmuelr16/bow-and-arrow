import AppKit
import RealityKit
import simd

/// The things on the range that can be hit, and what holds them up.
@MainActor enum Props {
    static let balloonColors = [V3(0.86, 0.20, 0.17), V3(0.95, 0.62, 0.12), V3(0.16, 0.50, 0.70), V3(0.45, 0.62, 0.20), V3(0.62, 0.26, 0.55)]
    private static let wood = Paint.plain(V3(0.34, 0.215, 0.125), roughness: 0.8), rope = Paint.plain(V3(0.66, 0.54, 0.36), roughness: 0.95)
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
            for (x, z) in [(Float(-0.62), Float(-0.20)), (0.62, -0.20), (0, -1.0)] {
                e.addChild(beam(V3(x * 1.35, 0, z), V3(x * 0.25, 2.5, -0.22), V3(0.075, 0, 0.055)))
            }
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
        let e = Entity(), front = ModelEntity(mesh: .generatePlane(width: r * 2, height: r * 2, cornerRadius: r), materials: [face!]); front.position.z = 0.002; e.addChild(front)
        let straw = ModelEntity(mesh: .generateCylinder(height: 0.16, radius: r + 0.03), materials: [Paint.plain(V3(0.62, 0.47, 0.25), roughness: 0.95)])
        straw.orientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0)); straw.position.z = -0.081; e.addChild(straw)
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
