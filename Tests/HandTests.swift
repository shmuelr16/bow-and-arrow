import XCTest
#if SWIFT_PACKAGE
@testable import Core
#endif
import simd

final class HandTests: XCTestCase {
    static let mesh = HandSurface.build(cell: 0.002)

    /// Every edge must join exactly two triangles, or the skin has a hole or a seam.
    func testSkinIsOneClosedSurface() {
        let m = Self.mesh; var ids: [V3: Int] = [:], edges: [SIMD2<Int>: Int] = [:]
        let id = m.positions.map { p -> Int in if let i = ids[p] { return i }; ids[p] = ids.count; return ids.count - 1 }
        var parent = Array(0..<ids.count)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for t in stride(from: 0, to: m.indices.count, by: 3) { for k in 0..<3 {
            let a = id[Int(m.indices[t + k])], b = id[Int(m.indices[t + (k + 1) % 3])]
            edges[SIMD2(min(a, b), max(a, b)), default: 0] += 1; parent[root(a)] = root(b)
        } }
        XCTAssertGreaterThan(m.positions.count, 10_000)
        XCTAssertEqual(edges.values.filter { $0 != 2 }.count, 0)
        XCTAssertEqual(Set((0..<ids.count).map(root)).count, 1, "one piece, no separate blocks")
    }
    func testTrianglesFaceOutward() {
        let m = Self.mesh; var wrong = 0
        for t in stride(from: 0, to: m.indices.count, by: 3) {
            let i = (0..<3).map { Int(m.indices[t + $0]) }, n = cross(m.positions[i[1]] - m.positions[i[0]], m.positions[i[2]] - m.positions[i[0]])
            if dot(n, m.normals[i[0]] + m.normals[i[1]] + m.normals[i[2]]) < 0 { wrong += 1 }
        }
        XCTAssertLessThan(Double(wrong) / Double(m.indices.count / 3), 0.001)
    }
    func testWeightsAreValid() {
        for (j, w) in zip(Self.mesh.joints, Self.mesh.weights) {
            XCTAssertEqual(w.sum(), 1, accuracy: 0.001); XCTAssertTrue(j.min() >= 0 && j.max() < Int32(HandRig.jointCount))
        }
    }
    func testRestPoseLeavesTheHandUnchanged() {
        let w = HandRig.worlds(HandShape(flex: Array(repeating: .zero, count: 5)))
        for j in 0..<HandRig.jointCount { let m = w[j] * HandRig.inverseBind[j]; for c in 0..<4 { XCTAssertLessThan(distance(m[c], matrix_identity_float4x4[c]), 0.0001) } }
    }
    func testBendingGoesTowardThePalm() {
        var s = HandShape(); s.flex[1] = V3(1.2, 1.2, 0.8)
        let w = HandRig.worlds(s), end = w[HandRig.bone(1, 2)].columns.3
        XCTAssertLessThan(end.y, HandRig.points[1][2].y - 0.03)
    }
}
