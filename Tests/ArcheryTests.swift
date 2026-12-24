import XCTest

final class ArcheryTests: XCTestCase {
    let cal = Calibration(isRightHanded: true, restDistance: 0.1, fullDistance: 0.5, aimCenterX: 0.6, aimCenterY: 0.5)

    /// Drives the interpreter at 30 fps with a given string reach (0 rest, 1 full).
    struct Rig {
        var it: ArcheryInterpreter, t = 0.0, shots: [Double] = [], last = ArcheryOutput(state: .searching)
        mutating func step(_ reach: Double?, fingers: FingerReading? = nil, body: Bool = true) {
            let c = it.calibration
            let bow = CGPoint(x: c.aimCenterX, y: c.aimCenterY)
            let string = reach.map { CGPoint(x: bow.x - (c.restDistance + $0 * (c.fullDistance - c.restDistance)), y: bow.y) }
            last = it.update(.init(time: t, bowHand: bow, stringHand: string, fingers: fingers, bodyVisible: body, aspect: 1))
            if let p = last.shotPower { shots.append(p) }
            t += 1.0 / 30
        }
        mutating func move(_ a: Double, _ b: Double, seconds: Double) {
            let n = Int(seconds * 30); for i in 1...n { step(a + (b - a) * Double(i) / Double(n)) }
        }
        mutating func hold(_ r: Double, _ s: Double) { move(r, r, seconds: s) }
    }
    func rig() -> Rig { Rig(it: ArcheryInterpreter(calibration: cal)) }
    let closed = FingerReading(openness: 0.1, confidence: 0.8), open = FingerReading(openness: 0.95, confidence: 0.8)

    func testFingerReleaseFiresOnceWithDrawPower() {
        var r = rig(); r.hold(0, 0.3); XCTAssertEqual(r.last.state, .aiming)
        r.move(0, 0.8, seconds: 0.8); XCTAssertEqual(r.last.state, .drawing)
        r.step(0.8, fingers: closed); r.hold(0.8, 0.5); r.step(0.8, fingers: open)
        XCTAssertEqual(r.last.state, .released)
        r.step(0.8, fingers: open); r.hold(0.8, 1.5)
        XCTAssertEqual(r.shots.count, 1); XCTAssertEqual(r.shots[0], 0.8, accuracy: 0.05)
    }
    func testUnclearFingersNeedTwoReadings() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.8, seconds: 0.8); r.step(0.8, fingers: closed)
        let weak = FingerReading(openness: 0.72, confidence: 0.45)
        r.step(0.8, fingers: weak); XCTAssertTrue(r.shots.isEmpty)
        r.step(0.8, fingers: weak); XCTAssertEqual(r.shots.count, 1)
    }
    func testOpenHandThatNeverGrippedDoesNotFire() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.8, seconds: 0.8)
        for _ in 0..<5 { r.step(0.8, fingers: open) }
        XCTAssertTrue(r.shots.isEmpty)
    }
    func testSharpPullFiresAtHeldPower() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.7, seconds: 0.8); r.hold(0.7, 0.6); r.move(0.7, 1.2, seconds: 0.15)
        XCTAssertEqual(r.shots.count, 1); XCTAssertEqual(r.shots.first ?? 0, 0.7, accuracy: 0.06)
    }
    func testDrawingVeryFastDoesNotFire() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 1, seconds: 0.2); r.hold(1, 1)
        XCTAssertTrue(r.shots.isEmpty); XCTAssertEqual(r.last.draw, 1, accuracy: 0.02)
    }
    func testSlowExtraPullAndJitterDoNotFire() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.6, seconds: 0.6); r.hold(0.6, 0.6); r.move(0.6, 1, seconds: 0.8)
        for i in 0..<60 { r.step(1 + (i % 2 == 0 ? 0.03 : -0.03)) }
        XCTAssertTrue(r.shots.isEmpty)
    }
    func testLettingDownDoesNotFire() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.8, seconds: 0.6); r.hold(0.8, 0.5); r.move(0.8, 0, seconds: 0.4); r.hold(0, 0.2)
        XCTAssertTrue(r.shots.isEmpty); XCTAssertEqual(r.last.state, .aiming)
    }
    func testLeavingTheFramePausesAndNeverFires() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.8, seconds: 0.6); r.step(0.8, fingers: closed); r.hold(0.8, 0.5)
        for _ in 0..<30 { r.step(nil, fingers: open, body: false) }
        XCTAssertEqual(r.last.state, .paused)
        r.step(1.3, fingers: open); r.hold(1.3, 0.5)
        XCTAssertTrue(r.shots.isEmpty)
        XCTAssertEqual(r.last.state, .aiming, "must bring the hands together again first")
        r.move(1.3, 0, seconds: 0.4); r.hold(0, 0.2); r.move(0, 0.5, seconds: 0.4)
        XCTAssertEqual(r.last.state, .drawing)
    }
    func testShortGapKeepsTheDraw() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.8, seconds: 0.6); r.hold(0.8, 0.5)
        for _ in 0..<5 { r.step(nil) }
        r.hold(0.8, 0.3)
        XCTAssertEqual(r.last.state, .drawing); XCTAssertTrue(r.shots.isEmpty)
    }

    func hand(tip: CGFloat) -> HandPose {
        var j: [HandJoint: TrackedPoint] = [.wrist: .init(position: CGPoint(x: 0.5, y: 0.8), confidence: 0.9)]
        for (i, m) in [HandJoint.indexMCP, .middleMCP, .ringMCP, .littleMCP].enumerated() {
            let x = 0.47 + CGFloat(i) * 0.02
            j[m] = .init(position: CGPoint(x: x, y: 0.7), confidence: 0.9)
            j[HandJoint(rawValue: m.rawValue + 3)!] = .init(position: CGPoint(x: x, y: 0.8 - 0.1 * tip), confidence: 0.9)
        }
        return HandPose(joints: j)
    }
    func testOpenHandAndFist() {
        XCTAssertGreaterThan(hand(tip: 2).fingerReading(aspect: 1)!.openness, 0.85)
        XCTAssertLessThan(hand(tip: 1).fingerReading(aspect: 1)!.openness, 0.2)
    }
    func testHandsGoToTheNearestWristEvenWhenVisionGuessesWrong() {
        let body = BodyPose(joints: [.leftWrist: .init(position: CGPoint(x: 0.5, y: 0.8), confidence: 0.9),
                                     .rightWrist: .init(position: CGPoint(x: 0.9, y: 0.8), confidence: 0.9)])
        let r = assignHands([(hand(tip: 2), .right)], body: body, aspect: 1)
        XCTAssertNotNil(r[.left]); XCTAssertNil(r[.right])
    }
    func testHandedness() {
        XCTAssertEqual(Calibration(isRightHanded: true).bowSide, .left)
        XCTAssertEqual(Calibration(isRightHanded: false).bowSide, .right)
    }
    func testCalibrationMeasuresBothPosesForBothHands() {
        for right in [true, false] {
            var s = CalibrationSession(isRightHanded: right), t = 0.0
            func hold(_ d: Double) {
                for _ in 0..<45 { s.update(time: t, bowHand: CGPoint(x: 0.4, y: 0.5), stringHand: CGPoint(x: 0.4 + d, y: 0.5), aspect: 1); t += 1.0 / 30 }
            }
            hold(0.4); XCTAssertEqual(s.step, .handsClose)
            hold(0.5); XCTAssertEqual(s.step, .handsClose, "hands apart must not count as close")
            hold(0.05); XCTAssertEqual(s.step, .fullDraw)
            hold(0.4); XCTAssertEqual(s.step, .done)
            XCTAssertEqual(s.result.restDistance, 0.05, accuracy: 0.01); XCTAssertEqual(s.result.fullDistance, 0.4, accuracy: 0.01)
        }
    }
    func testConfidenceIsTheMeanOfVisionJointValues() {
        let b = BodyPose(joints: [.neck: .init(position: .zero, confidence: 0.8), .nose: .init(position: .zero, confidence: 0.6),
                                  .root: .init(position: .zero, confidence: 0.1)])
        XCTAssertEqual(b.confidence, 0.7, accuracy: 0.001)
    }

    func at(_ x: CGFloat) -> HandPose { HandPose(joints: [.wrist: .init(position: CGPoint(x: x, y: 0.5), confidence: 0.9)]) }
    func testSeatedHandsWorkWithoutABody() {
        let same = assignHands([(at(0.3), .left), (at(0.7), .left)], body: nil, aspect: 1)
        XCTAssertEqual(same.count, 2, "both hands guessed as left must still give two hands")
        let kept = assignHands([(at(0.32), .right), (at(0.68), .left)], body: nil, previous: [.left: at(0.3), .right: at(0.7)], aspect: 1)
        XCTAssertEqual(kept[.left]!.joints[.wrist]!.position.x, 0.32, "a hand keeps its side when the guess flips")
    }
    func testHidingCloseHandsDoesNotNeedANewStart() {
        var r = rig(); r.hold(0, 0.3)
        for _ in 0..<20 { r.step(nil) }
        XCTAssertEqual(r.last.state, .paused)
        r.step(0.1); r.move(0.3, 0.7, seconds: 0.4)
        XCTAssertEqual(r.last.state, .drawing); XCTAssertTrue(r.shots.isEmpty)
    }
    func testDetectorSwitchIsNotASharpPull() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.6, seconds: 0.8); r.hold(0.6, 0.6)
        let c = cal, x = c.aimCenterX - (c.restDistance + 0.85 * 0.4)
        for i in 0..<20 {
            let o = r.it.update(.init(time: r.t, bowHand: CGPoint(x: c.aimCenterX, y: c.aimCenterY), stringHand: CGPoint(x: x, y: c.aimCenterY), fingers: nil, bodyVisible: true, aspect: 1, sourceChanged: i == 0))
            XCTAssertNil(o.shotPower); r.t += 1.0 / 30
        }
    }

    func aim(_ x: Double, _ y: Double, _ c: Calibration, wobble: Double = 0) -> [CGPoint] {
        var it = ArcheryInterpreter(calibration: c)
        return (0..<90).map { i in
            let p = CGPoint(x: x + (i % 2 == 0 ? wobble : -wobble), y: y)
            return it.update(.init(time: Double(i) / 30, bowHand: p, stringHand: p, fingers: nil, bodyVisible: true, aspect: 16.0 / 9)).aim
        }
    }
    func testAimUsesTheWholePicture() {
        let c = Calibration(aimCenterX: 0.35, aimCenterY: 0.55)
        XCTAssertEqual(aim(0.35, 0.55, c).last!.x, 0, accuracy: 0.01)
        XCTAssertEqual(aim(0.94, 0.94, c).last!.x, 1, accuracy: 0.02); XCTAssertEqual(aim(0.94, 0.94, c).last!.y, 1, accuracy: 0.02)
        XCTAssertEqual(aim(0.06, 0.06, c).last!.x, -1, accuracy: 0.02)
        XCTAssertEqual(aim(0.645, 0.55, c).last!.x, 0.5, accuracy: 0.03, "halfway to the edge is half the range")
    }
    func testTremblingHandAimsSteadily() {
        let xs = aim(0.5, 0.5, Calibration(aimCenterX: 0.5, aimCenterY: 0.5), wobble: 0.01).suffix(30).map(\.x)
        XCTAssertLessThan(xs.max()! - xs.min()!, 0.012)
    }
    func testHalfOpenLookingGripStillReleases() {
        var r = rig(); r.hold(0, 0.3); r.move(0, 0.8, seconds: 0.6)
        r.step(0.8, fingers: .init(openness: 0.5, confidence: 0.7)); r.hold(0.8, 0.2)
        r.step(0.8, fingers: .init(openness: 0.9, confidence: 0.7))
        XCTAssertEqual(r.shots.count, 1)
    }
}
