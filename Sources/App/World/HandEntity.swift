import AppKit
import RealityKit
import simd

/// One hand in the scene: a single skinned mesh driven by the hand skeleton.
@MainActor final class HandEntity {
    struct Assets: @unchecked Sendable { let mesh: HandMesh; let textures: HandTextures }
    /// Heavy work with no RealityKit in it, safe on any thread.
    nonisolated static func prepare() -> Assets { let m = HandSurface.build(); return Assets(mesh: m, textures: HandSkin.bake(m)) }

    static func material(_ t: HandTextures) throws -> PhysicallyBasedMaterial {
        func texture(_ i: CGImage, _ s: TextureResource.Semantic) throws -> MaterialParameters.Texture { .init(try TextureResource(image: i, options: .init(semantic: s))) }
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: NSColor(srgbRed: 0.93, green: 0.84, blue: 0.77, alpha: 1), texture: try texture(t.color, .color))
        m.normal = .init(texture: try texture(t.normal, .normal))
        m.roughness = .init(scale: 1, texture: try texture(t.roughness, .raw))
        m.metallic = .init(floatLiteral: 0); m.specular = .init(floatLiteral: 0.42)
        m.emissiveColor = .init(color: .white, texture: try texture(t.glow, .color)); m.emissiveIntensity = 0.10
        m.sheen = .init(tint: .init(red: 0.35, green: 0.16, blue: 0.10, alpha: 1))
        return m
    }

    let entity: ModelEntity
    private let mirrored: Bool

    init(mesh: HandMesh, material: PhysicallyBasedMaterial, mirrored: Bool) throws {
        self.mirrored = mirrored
        var m = mesh
        if mirrored {
            let flip = V3(-1, 1, 1)
            m.positions = m.positions.map { $0 * flip }; m.normals = m.normals.map { $0 * flip }; m.tangents = m.tangents.map { $0 * flip }
            for i in stride(from: 0, to: m.indices.count, by: 3) { m.indices.swapAt(i + 1, i + 2) }
        }
        let rest = Self.transforms(HandShape(flex: Array(repeating: .zero, count: 5)), mirrored)
        let bones = SkinnedMesh.Bones(names: HandRig.names, parents: HandRig.parents, inverseBind: HandRig.inverseBind.map { Self.mirror($0, mirrored) }, rest: rest)
        entity = ModelEntity(mesh: try SkinnedMesh.make(m, bones: bones, mirrored: mirrored), materials: [material])
    }

    /// `forearm` stretches the arm past the wrist, so its end stays out of view.
    func apply(_ shape: HandShape, forearm: Float = 1) {
        var t = Self.transforms(shape, mirrored); t[HandRig.forearm].scale.z = forearm; entity.jointTransforms = t
    }

    private static func mirror(_ m: simd_float4x4, _ on: Bool) -> simd_float4x4 { let s = simd_float4x4(diagonal: SIMD4(on ? -1 : 1, 1, 1, 1)); return s * m * s }
    private static func transforms(_ shape: HandShape, _ mirrored: Bool) -> [Transform] {
        HandRig.locals(shape).map { l in
            guard mirrored else { return Transform(rotation: l.rotation, translation: l.translation) }
            let q = l.rotation.vector
            return Transform(rotation: simd_quatf(ix: q.x, iy: -q.y, iz: -q.z, r: q.w), translation: l.translation * V3(-1, 1, 1))
        }
    }
}
