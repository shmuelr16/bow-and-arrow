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
        m.baseColor = .init(tint: .white, texture: try texture(t.color, .color))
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
        let k: Float = mirrored ? -1 : 1, flip = V3(k, 1, 1)
        var part = MeshResource.Part(id: "skin", materialIndex: 0)
        part.positions = MeshBuffer(mesh.positions.map { $0 * flip })
        part.normals = MeshBuffer(mesh.normals.map { $0 * flip })
        part.tangents = MeshBuffer(mesh.tangents.map { $0 * flip })
        part.bitangents = MeshBuffer(zip(mesh.normals, mesh.tangents).map { cross($0, $1) * flip })
        part.textureCoordinates = MeshBuffer(mesh.uvs.map { SIMD2($0.x, 1 - $0.y) })
        var index = mesh.indices
        if mirrored { for i in stride(from: 0, to: index.count, by: 3) { index.swapAt(i + 1, i + 2) } }
        part.triangleIndices = MeshBuffer(index)
        part.skeletonID = "bones"
        let influences = zip(mesh.joints, mesh.weights).flatMap { j, w in (0..<4).map { MeshJointInfluence(jointIndex: Int(j[$0]), weight: w[$0]) } }
        part.jointInfluences = .init(influences: MeshBuffers.JointInfluences(influences), influencesPerVertex: 4)

        let rest = Self.transforms(HandShape(flex: Array(repeating: .zero, count: 5)), mirrored)
        let joints = (0..<HandRig.jointCount).map { j in
            MeshResource.Skeleton.Joint(name: HandRig.names[j], parentIndex: HandRig.parents[j],
                                        inverseBindPoseMatrix: Self.mirror(HandRig.inverseBind[j], mirrored), restPoseTransform: rest[j])
        }
        var contents = MeshResource.Contents()
        contents.skeletons = [MeshResource.Skeleton(id: "bones", joints: joints)]
        contents.models = [MeshResource.Model(id: "hand", parts: [part])]
        contents.instances = [MeshResource.Instance(id: "hand", model: "hand")]
        entity = ModelEntity(mesh: try MeshResource.generate(from: contents), materials: [material])
    }

    func apply(_ shape: HandShape) { entity.jointTransforms = Self.transforms(shape, mirrored) }

    private static func mirror(_ m: simd_float4x4, _ on: Bool) -> simd_float4x4 { let s = simd_float4x4(diagonal: SIMD4(on ? -1 : 1, 1, 1, 1)); return s * m * s }
    private static func transforms(_ shape: HandShape, _ mirrored: Bool) -> [Transform] {
        HandRig.locals(shape).map { l in
            guard mirrored else { return Transform(rotation: l.rotation, translation: l.translation) }
            let q = l.rotation.vector
            return Transform(rotation: simd_quatf(ix: q.x, iy: -q.y, iz: -q.z, r: q.w), translation: l.translation * V3(-1, 1, 1))
        }
    }
}
