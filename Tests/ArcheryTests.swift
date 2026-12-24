import XCTest

final class ArcheryTests: XCTestCase {
    static let size = 0.12, rest = 1.6 * 0.12, span = 1.8 * 0.12

    /// Plays at 30 fps with a given string reach (0 hands close, 1 full draw).
    struct Rig {
        var it = ArcheryInterpreter(), t = 0.0, shots: [Double] = [], last = ArcheryOutput(state: .searching)
        var bow = CGPoint(x: 0.6, y: 0.5), sway = CGPoint.zero, noise = 0.0, seed: UInt64 = 7
        mutating func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 2 - 1 }
        mutating func step(_ reach: Double?, fingers: FingerReading? = nil, seesBow: Bool = true, visible: Bool = true) {
            var b = CGPoint(x: bow.x + sway.x, y: bow.y + sway.y)
            var s = reach.map { CGPoint(x: b.x - (rest + $0 * span), y: b.y) }
            b.x += random() * noise; b.y += random() * noise
            if s != nil { s!.x += random() * noise; s!.y += random() * noise }
            last = it.update(.init(time: t, bowHand: seesBow ? b : nil, stringHand: s, handSize: size,
                                   torso: CGPoint(x: 0.5 + sway.x, y: 0.7 + sway.y), fingers: fingers, playerVisible: visible, aspect: 1))
            if let p = last.shotPower { shots.append(p) }
            t += 1.0 / 30
        }
        mutating func move(_ a: Double, _ b: Double, seconds: Double) { let n = Int(seconds * 30); for i in 1...n { step(a + (b - a) * Double(i) / Double(n)) } }
        mutating func hold(_ r: Double, _ s: Double) { move(r, r, seconds: s) }
        /// Hands close, then drawn, with the string hand closed.
        mutating func draw(_ r: Double) { hold(0, 0.8); move(0, r, seconds: 0.6); step(r, fingers: FingerReading(openness: 0.1, confidence: 0.8)) }
    }
    let open = FingerReading(openness: 0.95, confidence: 0.8)

    func testOpeningTheFingersFiresOnce() {
        var r = Rig(); r.draw(0.8); XCTAssertEqual(r.last.state, .drawing)
        r.hold(0.8, 0.3); r.step(0.8, fingers: open); XCTAssertEqual(r.last.state, .released)
        r.step(0.8, fingers: open); r.hold(0.8, 1.5)
        XCTAssertEqual(r.shots.count, 1); XCTAssertEqual(r.shots.first ?? 0, 0.8, accuracy: 0.05)
    }
    func testUnclearFingersNeedTwoReadings() {
        var r = Rig(); r.draw(0.8); let weak = FingerReading(openness: 0.72, confidence: 0.4)
        r.step(0.8, fingers: weak); XCTAssertTrue(r.shots.isEmpty)
        r.step(0.8, fingers: weak); XCTAssertEqual(r.shots.count, 1)
    }
    func testHandThatWasAlwaysOpenDoesNotFire() {
        var r = Rig(); r.hold(0, 0.8); r.move(0, 0.8, seconds: 0.6)
        for _ in 0..<5 { r.step(0.8, fingers: open) }
        XCTAssertTrue(r.shots.isEmpty)
    }
    func testDrawKeepsItsPowerWhenTheHandDriftsBack() {
        var r = Rig(); r.draw(0.9); r.move(0.9, 0.4, seconds: 0.5); r.step(0.4, fingers: open)
        XCTAssertEqual(r.shots.first ?? 0, 0.9, accuracy: 0.05)
    }
    func testRestlessPlayerNeverFiresByMistakeAndCanStillShoot() {
        var r = Rig(); r.noise = 0.012; r.draw(0.8)
        for i in 0..<300 {      // ten seconds of swaying, drifting and trembling
            r.sway = CGPoint(x: 0.05 * sin(Double(i) * 0.09), y: 0.03 * sin(Double(i) * 0.13))
            r.step(0.8 + 0.25 * sin(Double(i) * 0.15), fingers: i % 5 == 0 ? FingerReading(openness: 0.2 + 0.1 * sin(Double(i)), confidence: 0.7) : nil)
        }
        XCTAssertTrue(r.shots.isEmpty); XCTAssertEqual(r.last.state, .drawing)
        r.step(0.8, fingers: open); XCTAssertEqual(r.shots.count, 1)
    }
    func testRestlessPlayerWithUnreadableFingersNeverFiresByMistake() {
        var r = Rig(); r.noise = 0.012; r.hold(0, 0.8); r.move(0, 0.8, seconds: 0.6)
        for i in 0..<300 { r.step(0.8 + 0.25 * sin(Double(i) * 0.15)) }
        XCTAssertTrue(r.shots.isEmpty)
    }
    func testSharpPullFiresOnlyWhenFingersCannotBeRead() {
        var r = Rig(); r.hold(0, 0.8); r.move(0, 0.6, seconds: 0.6); r.hold(0.6, 0.6); r.move(0.6, 1.5, seconds: 0.2); r.hold(1.5, 0.2)
        XCTAssertEqual(r.shots.count, 1)
        var q = Rig(); q.draw(0.6); q.hold(0.6, 0.5); q.step(0.6, fingers: FingerReading(openness: 0.1, confidence: 0.8)); q.move(0.6, 1.5, seconds: 0.2); q.hold(1.5, 0.2)
        XCTAssertTrue(q.shots.isEmpty)
    }
    func testDrawingVeryFastDoesNotFire() {
        var r = Rig(); r.hold(0, 0.8); r.move(0, 1.2, seconds: 0.2); r.hold(1.2, 1)
        XCTAssertTrue(r.shots.isEmpty); XCTAssertEqual(r.last.draw, 1, accuracy: 0.02)
    }
    func testLettingDownDoesNotFire() {
        var r = Rig(); r.draw(0.8); r.move(0.8, 0, seconds: 0.4); r.hold(0, 0.6)
        XCTAssertTrue(r.shots.isEmpty); XCTAssertEqual(r.last.state, .aiming); XCTAssertEqual(r.last.draw, 0)
    }
    func testLosingOneHandKeepsTheDraw() {
        var r = Rig(); r.draw(0.8)
        for _ in 0..<90 { r.step(nil) }
        XCTAssertEqual(r.last.state, .drawing)
        for _ in 0..<30 { r.step(0.8, seesBow: false) }
        XCTAssertEqual(r.last.state, .drawing); XCTAssertEqual(r.last.draw, 0.8, accuracy: 0.05); XCTAssertTrue(r.shots.isEmpty)
    }
    func testLeavingPausesAndNeverFires() {
        var r = Rig(); r.draw(0.8)
        for _ in 0..<60 { r.step(nil, fingers: open, seesBow: false, visible: false) }
        XCTAssertEqual(r.last.state, .paused)
        r.step(1.2, fingers: open); r.hold(1.2, 0.5); r.step(1.2, fingers: open)
        XCTAssertTrue(r.shots.isEmpty)
        r.draw(0.6); XCTAssertEqual(r.last.state, .drawing)
    }

    // MARK: Aim

    func testSwayingWithTheWholeBodyHardlyMovesTheAim() {
        var r = Rig(); r.hold(0, 1.5); var worst = 0.0
        for i in 0..<150 { r.sway = CGPoint(x: 0.06 * sin(Double(i) * 0.08), y: 0); r.step(0); worst = max(worst, abs(r.last.aim.x)) }
        XCTAssertLessThan(worst, 0.09, "the same sway without correction would be about 0.19")
    }
    func testTremblingHandAimsSteadily() {
        var r = Rig(); r.noise = 0.008; r.draw(0.8); r.hold(0.8, 0.5); var xs: [Double] = []
        for _ in 0..<90 { r.step(0.8); xs.append(r.last.aim.x) }
        XCTAssertLessThan(xs.max()! - xs.min()!, 0.02)
    }
    func testHandReachesEveryEdge() {
        for (x, y, ax, ay) in [(0.97, 0.97, 1.0, 1.0), (0.03, 0.03, -1, -1)] {
            var r = Rig(); r.hold(0, 0.8); r.bow = CGPoint(x: x, y: y); r.hold(0, 1.5)
            XCTAssertEqual(r.last.aim.x, ax, accuracy: 0.03); XCTAssertEqual(r.last.aim.y, ay, accuracy: 0.03)
        }
    }
    func testAimAssistPullsOnlyNearTheTarget() {
        XCTAssertEqual(AimAssist.apply(CGPoint(x: 0.5, y: 0), target: .zero, radius: 0.35).x, 0.5)
        XCTAssertLessThan(AimAssist.apply(CGPoint(x: 0.1, y: 0), target: .zero, radius: 0.35).x, 0.06)
    }

    // MARK: Hands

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
}
