import AppKit
import RealityKit
import simd

/// Turns plain arrays into a RealityKit mesh, with or without a skeleton.
enum SkinnedMesh {
    struct Bones { var names: [String], parents: [Int?], inverseBind: [simd_float4x4], rest: [Transform] }

    @MainActor static func make(_ m: HandMesh, bones: Bones?, mirrored: Bool = false) throws -> MeshResource {
        var part = MeshResource.Part(id: "part", materialIndex: 0)
        part.positions = MeshBuffer(m.positions); part.normals = MeshBuffer(m.normals); part.tangents = MeshBuffer(m.tangents)
        part.bitangents = MeshBuffer(zip(m.normals, m.tangents).map { cross($0, $1) * (mirrored ? -1 : 1) })
        part.textureCoordinates = MeshBuffer(m.uvs.map { SIMD2($0.x, 1 - $0.y) })
        part.triangleIndices = MeshBuffer(m.indices)
        var contents = MeshResource.Contents()
        if let b = bones {
            part.skeletonID = "bones"
            let influences = zip(m.joints, m.weights).flatMap { j, w in (0..<4).map { MeshJointInfluence(jointIndex: Int(j[$0]), weight: w[$0]) } }
            part.jointInfluences = .init(influences: MeshBuffers.JointInfluences(influences), influencesPerVertex: 4)
            contents.skeletons = [MeshResource.Skeleton(id: "bones", joints: b.names.indices.map {
                .init(name: b.names[$0], parentIndex: b.parents[$0], inverseBindPoseMatrix: b.inverseBind[$0], restPoseTransform: b.rest[$0]) })]
        }
        contents.models = [MeshResource.Model(id: "model", parts: [part])]
        contents.instances = [MeshResource.Instance(id: "model", model: "model")]
        return try MeshResource.generate(from: contents)
    }
}

extension HandMesh {
    /// Adds a triangle list and works out smooth normals. Points in the same place share a normal.
    mutating func smooth() {
        var sum: [V3: V3] = [:]
        for t in stride(from: 0, to: indices.count, by: 3) {
            let a = positions[Int(indices[t])], b = positions[Int(indices[t + 1])], c = positions[Int(indices[t + 2])], n = cross(b - a, c - a)
            for p in [a, b, c] { sum[p, default: .zero] += n }
        }
        normals = positions.map { let n = sum[$0] ?? V3(0, 1, 0); return length(n) > 0 ? normalize(n) : V3(0, 1, 0) }
        tangents = normals.map(HandMesh.tangent)
    }
}

enum Paint {
    static func image(_ w: Int, _ h: Int, _ f: @escaping (Float, Float) -> V3) -> CGImage {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        b.withUnsafeMutableBufferPointer { p in
            let out = SendableBox(p)
            DispatchQueue.concurrentPerform(iterations: h) { y in for x in 0..<w {
                let c = simd_clamp(f((Float(x) + 0.5) / Float(w), (Float(y) + 0.5) / Float(h)), .zero, V3(repeating: 1)) * 255, k = (y * w + x) * 4
                out.value[k] = UInt8(c.x); out.value[k + 1] = UInt8(c.y); out.value[k + 2] = UInt8(c.z)
            } }
        }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(b) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
    @MainActor static func material(_ image: CGImage, roughness: Float, repeats: Float = 1) throws -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: .white, texture: .init(try TextureResource(image: image, options: .init(semantic: .color))))
        m.roughness = .init(floatLiteral: roughness); m.metallic = .init(floatLiteral: 0)
        m.textureCoordinateTransform = .init(scale: SIMD2(repeating: repeats))
        return m
    }
    @MainActor static func plain(_ c: V3, roughness: Float = 0.8, metallic: Float = 0) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        m.roughness = .init(floatLiteral: roughness); m.metallic = .init(floatLiteral: metallic)
        return m
    }
}
