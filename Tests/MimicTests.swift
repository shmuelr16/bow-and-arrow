import XCTest
#if SWIFT_PACKAGE
@testable import Core
#endif
import simd

final class MimicTests: XCTestCase {
    /// What the camera would see of a hand turned and bent like this, in the mirrored picture.
    func picture(_ turn: simd_quatf, curl: [Float] = [0, 0, 0, 0, 0], at: SIMD2<Float> = SIMD2(0.5, 0.5), scale: Float = 1.6, left: Bool = false) -> HandPose {
        let w = HandRig.worlds(HandMimic.shape(curl)); var pose = HandPose(joints: [:])
        func add(_ j: HandJoint, _ p: V3) { var q = turn.act(p); if left { q.x = -q.x }; pose.joints[j] = TrackedPoint(position: CGPoint(x: Double(at.x + q.x * scale), y: Double(1 - (at.y + q.y * scale))), confidence: 0.9) }
        add(.wrist, .zero)
        for f in 0..<5 {
            for s in 0..<3 { let c = w[HandRig.bone(f, s)].columns.3; add(HandJoint(rawValue: 1 + 4 * f + s)!, V3(c.x, c.y, c.z)) }
            let t = w[HandRig.bone(f, 2)] * SIMD4(0, 0, -Grip.length(f, 2), 1); add(HandJoint(rawValue: 4 + 4 * f)!, V3(t.x, t.y, t.z))
        }
        return pose
    }
    func follow(_ m: inout HandMimic, _ pose: HandPose?, side: Side = .right, seconds: Double = 1.5, from: Double = 0) -> HandMotion? {
        var out: HandMotion?; for i in 0..<Int(seconds * 30) { out = m.update(pose: pose, palm: pose?.palm, side: side, aspect: 1, time: from + Double(i) / 30) }; return out
    }

    func testTheHandTurnsLikeThePlayersHand() {
        for (f, b) in [(V3(0, 1, -0.3), V3(0, 0.3, 1)), (V3(-0.5, 0.8, -0.4), V3(0, 0.3, 1)), (V3(0.5, 0.8, -0.4), V3(0.3, 0.2, 0.9)), (V3(0, 0.5, -0.9), V3(0, 0.9, 0.5)), (V3(0, 0.9, -0.4), V3(-0.9, 0, 0.3)), (V3(0, 0.95, -0.3), V3(0, -0.3, -0.95))] {
            for left in [false, true] {
                let r = HandMimic.rotation(forward: normalize(f), back: normalize(b)); var m = HandMimic()
                let out = follow(&m, picture(r, left: left), side: left ? .left : .right)!, flip = V3(left ? -1 : 1, 1, 1)
                XCTAssertGreaterThan(dot(out.forward, r.act(V3(0, 0, -1)) * flip), 0.95, "\(f) left \(left)"); XCTAssertGreaterThan(dot(out.back, r.act(V3(0, 1, 0)) * flip), 0.93, "\(b) left \(left)")
            }
        }
    }
    func testEveryFingerIsCopied() {
        let r = HandMimic.rotation(forward: V3(0, 1, -0.1), back: V3(0, 0.1, 1))
        for c in [[0, 0, 0, 0, 0], [1, 1, 1, 1, 1], [1, 0, 1, 1, 1], [1, 0, 0, 1, 1], [0, 1, 1, 1, 0]] as [[Float]] {
            var m = HandMimic(); let out = follow(&m, picture(r, curl: c))!
            for f in 0..<5 { XCTAssertEqual(out.curl[f] > 0.5, c[f] > 0.5, "finger \(f) of \(c): \(out.curl)") }
        }
    }
    func testTheHandGoesWhereThePlayersHandGoes() {
        let r = HandMimic.rotation(forward: V3(0, 1, -0.1), back: V3(0, 0.1, 1)); var m = HandMimic()
        XCTAssertLessThan(length(follow(&m, picture(r))!.place), 0.002)
        let out = follow(&m, picture(r, at: SIMD2(0.65, 0.6)), from: 1.5)!; XCTAssertEqual(out.place.x, 0.09, accuracy: 0.01); XCTAssertEqual(out.place.y, 0.06, accuracy: 0.01)
        XCTAssertLessThan(length(follow(&m, picture(r), from: 3)!.place), 0.01)
    }
    func testAStillHandDoesNotMoveInTheGame() {
        let pose = picture(HandMimic.rotation(forward: V3(0, 1, -0.4), back: V3(0, 0.4, 1))); var m = HandMimic(), seed: UInt64 = 5
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 2 - 1 }
        _ = follow(&m, pose); let start = m.motion!; var most: Float = 0, turn: Float = 0
        for i in 0..<300 {
            var p = pose; for j in p.joints.keys { p.joints[j]!.position.x += random() * 0.004; p.joints[j]!.position.y += random() * 0.004 }
            let out = m.update(pose: p, palm: p.palm, side: .right, aspect: 1, time: 1.5 + Double(i) / 30)!; most = max(most, distance(out.place, start.place)); turn = max(turn, distance(out.forward, start.forward))
        }
        XCTAssertLessThan(most, 0.003); XCTAssertLessThan(turn, 0.15)
    }
    func testALostHandWaitsThenLetsGo() {
        var m = HandMimic(); _ = follow(&m, picture(HandMimic.rotation(forward: V3(0, 1, 0), back: V3(0, 0, 1))))
        XCTAssertNotNil(follow(&m, nil, seconds: 0.5, from: 1.5)); XCTAssertNil(follow(&m, nil, seconds: 1.5, from: 2))
        let r = HandMimic.rotation(forward: V3(0, 1, 0), back: V3(0, 0, 1)), out = follow(&m, picture(r, at: SIMD2(0.65, 0.5)), from: 3.5)!
        XCTAssertEqual(out.place.x, 0.09, accuracy: 0.01, "comes back where it really is")
    }
}
