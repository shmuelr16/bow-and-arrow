import XCTest
#if SWIFT_PACKAGE
@testable import Core
#endif

final class FlowTests: XCTestCase {
    /// Smooth random texture, shifted by (dx, dy) pixels.
    func image(dx: Float, dy: Float) -> LumaPyramid {
        let w = 320, h = 180
        var px = [Float](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let u = Float(x) - dx, v = Float(y) - dy
            px[y * w + x] = 128 + 40 * sin(u * 0.21 + v * 0.05) + 40 * sin(v * 0.17 - u * 0.08) + 25 * sin((u + v) * 0.4)
        } }
        return LumaPyramid(width: w, height: h, pixels: px)
    }

    func testTracksSubpixelAndLargeMotion() throws {
        let p = CGPoint(x: 0.5, y: 0.5)
        for (dx, dy) in [(0.4, -0.3), (3, 2), (9, -6)] as [(Float, Float)] {
            let q = try XCTUnwrap(OpticalFlow.track(p, from: image(dx: 0, dy: 0), to: image(dx: dx, dy: dy)))
            XCTAssertEqual(q.x, p.x + CGFloat(dx) / 320, accuracy: 0.001)
            XCTAssertEqual(q.y, p.y + CGFloat(dy) / 180, accuracy: 0.0015)
        }
    }

    func testFlatImageIsNotTracked() {
        let flat = LumaPyramid(width: 320, height: 180, pixels: .init(repeating: 90, count: 320 * 180))
        XCTAssertNil(OpticalFlow.track(CGPoint(x: 0.5, y: 0.5), from: flat, to: flat))
    }

    func testLateDetectionCatchesUpToNewestFrame() {
        var history = FrameHistory()
        for i in 0..<10 { history.append(image(dx: Float(i) * 2, dy: 0), index: i) }
        let pose = BodyPose(joints: [.leftWrist: .init(position: CGPoint(x: 0.4, y: 0.5), confidence: 0.9)])
        let now = history.catchUp(pose, from: 4)
        XCTAssertEqual(now.joints[.leftWrist]!.position.x, 0.4 + 10.0 / 320, accuracy: 0.002)
        XCTAssertEqual(now.joints[.leftWrist]!.confidence, 0.9)
    }

    func testOneFrameOfTrackingIsFastEnough() {
        let a = image(dx: 0, dy: 0), b = image(dx: 3, dy: 1)
        var joints: [HandJoint: TrackedPoint] = [:]
        for j in HandJoint.allCases { joints[j] = .init(position: CGPoint(x: 0.2 + Double(j.rawValue) * 0.03, y: 0.5), confidence: 0.9) }
        let pose = HandPose(joints: joints), start = Date()
        for _ in 0..<30 { _ = OpticalFlow.advance(pose, from: a, to: b) }
        let ms = Date().timeIntervalSince(start) * 1000 / 30
        print("21 points per frame: \(ms) ms")
        XCTAssertLessThan(ms, 12)
    }

    func testFilterSteadiesNoiseButFollowsFastMotion() {
        var f = OneEuroFilter(), worst: CGFloat = 0
        for i in 0..<90 {
            let out = f.filter(CGPoint(x: 0.5 + (i % 2 == 0 ? 0.004 : -0.004), y: 0.5), at: Double(i) / 30)
            if i > 30 { worst = max(worst, abs(out.x - 0.5)) }
        }
        XCTAssertLessThan(worst, 0.0025)
        var g = OneEuroFilter(), out = CGPoint.zero
        for i in 0..<15 { out = g.filter(CGPoint(x: Double(i) / 30, y: 0.5), at: Double(i) / 30) }   // one frame width per second
        XCTAssertEqual(out.x, 14.0 / 30, accuracy: 0.035)   // under about one camera frame behind
    }
}
