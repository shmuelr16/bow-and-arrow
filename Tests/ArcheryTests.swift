import XCTest
import simd

final class ArcheryTests: XCTestCase {
    /// Plays at 30 fps, with a finger reading on every fifth frame, like the real detector.
    struct Rig {
        var it = ArcheryInterpreter(), t = 0.0, frame = 0, shots: [Double] = [], states: [ShotState] = [], last = ArcheryOutput(state: .searching)
        var at = CGPoint(x: 0.5, y: 0.5), sway = CGPoint.zero, noise = 0.0, fingerNoise = 0.0, seed: UInt64 = 7
        mutating func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 2 - 1 }
        var bowOpenness: Double? = 0.1, bowVisible = true, stringVisible = true, playerVisible = true
        /// `openness` is the string hand's; `visible` covers both hands.
        mutating func step(_ openness: Double?, visible: Bool = true) {
            let p = CGPoint(x: at.x + sway.x + random() * noise, y: at.y + sway.y + random() * noise), q = CGPoint(x: 0.8 + sway.x, y: 0.5 + sway.y)
            func reading(_ o: Double?, _ seen: Bool) -> FingerReading? { frame % 5 == 0 && seen ? o.map { FingerReading(openness: $0 + random() * fingerNoise, confidence: 0.7) } : nil }
            let bow = visible && bowVisible, string = visible && stringVisible
            last = it.update(.init(time: t, bowHand: bow ? p : nil, stringHand: string ? q : nil, bowFingers: reading(bowOpenness, bow), stringFingers: reading(openness, string),
                                   torso: visible || playerVisible ? CGPoint(x: 0.5 + sway.x, y: 0.7 + sway.y) : nil, playerVisible: playerVisible, aspect: 1))
            if let p = last.shotPower { shots.append(p) }
            if states.last != last.state { states.append(last.state) }
            t += 1.0 / 30; frame += 1
        }
        mutating func show(_ openness: Double?, _ seconds: Double, visible: Bool = true) { for _ in 0..<Int(seconds * 30) { step(openness, visible: visible) } }
    }
    let fist = 0.1, open = 0.95

    func testFistDrawsAndOpenHandShootsOnce() {
        var r = Rig(); r.show(open, 1); XCTAssertEqual(r.last.state, .aiming); XCTAssertTrue(r.last.ready)
        r.show(fist, 1.6); XCTAssertEqual(r.last.state, .drawing); XCTAssertEqual(r.last.draw, 1)
        r.show(open, 2)
        XCTAssertEqual(r.shots, [1]); XCTAssertEqual(r.states, [.aiming, .drawing, .released, .aiming])
    }
    func testShootingManyTimesInARow() {
        var r = Rig(); r.show(open, 1)
        for _ in 0..<5 { r.show(fist, 1.4); r.show(open, 1.2) }
        XCTAssertEqual(r.shots.count, 5)
    }
    func testShortFistGivesLessPowerAndATwitchGivesNone() {
        var r = Rig(); r.show(open, 1); r.show(fist, 0.8); r.show(open, 1.5)
        XCTAssertEqual(r.shots.count, 1); XCTAssertLessThan(r.shots[0], 0.9)
        r.show(fist, 0.34); r.show(open, 1); XCTAssertEqual(r.shots.count, 1)
    }
    /// The complaint this design answers: a moving player must not make the state jump.
    func testRestlessPlayerKeepsOneCalmState() {
        var r = Rig(); r.noise = 0.015; r.fingerNoise = 0.15; r.show(0.85, 1)
        func wander(_ openness: Double) {
            for i in 0..<450 { r.sway = CGPoint(x: 0.12 * sin(Double(i) * 0.09), y: 0.06 * sin(Double(i) * 0.13)); r.at.x = 0.5 + 0.2 * sin(Double(i) * 0.05); r.step(openness) }
        }
        wander(0.85); XCTAssertEqual(r.states, [.aiming])
        wander(0.2); XCTAssertEqual(r.states, [.aiming, .drawing]); XCTAssertTrue(r.shots.isEmpty)
        r.show(0.85, 1); XCTAssertEqual(r.shots.count, 1)
    }
    func testOneWrongReadingChangesNothing() {
        var r = Rig(); r.show(open, 1); r.show(fist, 1); r.show(open, 1.0 / 6); r.show(fist, 1)
        XCTAssertTrue(r.shots.isEmpty); XCTAssertEqual(r.last.state, .drawing)
    }
    func testHandWhoseFistLooksHalfOpenStillWorks() {
        var r = Rig(); r.show(0.9, 1); r.show(0.4, 1.4); r.show(0.9, 1)
        XCTAssertEqual(r.shots.count, 1)
    }
    func testShortLossKeepsTheDraw() {
        var r = Rig(); r.show(open, 1); r.show(fist, 1.4); r.show(nil, 1.2, visible: false)
        XCTAssertEqual(r.last.state, .drawing)
        r.show(open, 1); XCTAssertEqual(r.shots.count, 1)
    }
    func testLeavingPausesAndNeverFires() {
        var r = Rig(); r.show(open, 1); r.show(fist, 1.4); r.playerVisible = false; r.show(nil, 4, visible: false)
        XCTAssertEqual(r.last.state, .paused)
        r.show(open, 1); XCTAssertTrue(r.shots.isEmpty)
        r.show(nil, 4, visible: false); r.show(fist, 1.5); XCTAssertEqual(r.last.state, .aiming, "must show an open hand first")
    }

    // MARK: Hands that disappear

    /// The complaint: detection drops out every second. The game must not care.
    func testHandsThatKeepVanishingChangeNothing() {
        var r = Rig(); r.show(open, 1)
        for i in 0..<300 { r.stringVisible = i % 30 < 15; r.bowVisible = i % 40 > 18; r.step(fist) }
        XCTAssertEqual(r.states, [.aiming, .drawing]); XCTAssertTrue(r.shots.isEmpty)
        r.stringVisible = true; r.show(open, 1); XCTAssertEqual(r.shots.count, 1)
    }
    func testPlayerInViewWithoutHandsIsNotPaused() {
        var r = Rig(); r.show(open, 1); r.show(nil, 8, visible: false); XCTAssertEqual(r.states, [.aiming])
    }
    func testAimWaitsForTheBowHand() {
        var r = Rig(); r.show(open, 1); r.at.x = 0.6; r.show(open, 1); let before = r.last.aim.x
        r.bowVisible = false; r.show(open, 2); XCTAssertEqual(r.last.aim.x, before, accuracy: 0.0001)
        r.bowVisible = true; r.show(open, 0.2); XCTAssertEqual(r.last.aim.x, before, accuracy: 0.05)
    }
    func testLongLostStringHandLetsDownWithoutShooting() {
        var r = Rig(); r.show(open, 1); r.show(fist, 1.4); r.stringVisible = false; r.show(nil, 7)
        XCTAssertEqual(r.last.state, .aiming); XCTAssertTrue(r.shots.isEmpty)
    }
    func testBowFistNeverDrawsWhenTheOtherHandDisappears() {
        var r = Rig(); r.bowOpenness = open; r.show(open, 1); r.bowOpenness = fist; r.show(open, 1)
        r.stringVisible = false; r.show(nil, 6); XCTAssertEqual(r.states, [.aiming])
    }
    func testOneHandAloneCanPlay() {
        var r = Rig(); r.stringVisible = false; r.bowOpenness = open; r.show(nil, 1); XCTAssertTrue(r.last.oneHanded)
        r.bowOpenness = fist; r.show(nil, 1.4); XCTAssertEqual(r.last.state, .drawing)
        r.bowOpenness = open; r.show(nil, 1); XCTAssertEqual(r.shots.count, 1)
    }
    /// Someone who only roughly follows the target, trembles and sways should still hit well.
    func testClumsyPlayerHitsTheTarget() {
        var scores: [Int] = []
        for n in 0..<20 {
            var r = Rig(); r.seed = UInt64(n * 7919 + 3); r.noise = 0.01; r.fingerNoise = 0.1; r.show(open, 1)
            let missBy = CGPoint(x: r.random() * 0.06, y: r.random() * 0.06)
            r.at.x += missBy.x; r.at.y += missBy.y; r.show(open, 0.5)
            for i in 0..<45 { r.sway.x = 0.04 * sin(Double(i) * 0.1); r.step(fist) }
            var aim: CGPoint?
            for _ in 0..<30 where aim == nil { r.step(open); if r.last.shotPower != nil { aim = r.last.aim } }
            guard let aim else { XCTFail("no shot"); continue }
            let a = AimAssist.apply(aim, target: .zero, radius: 0.6), d = Sight.turn(a).act(V3(0, 0, -Flight.targetDistance)) - V3(0, 0, -Flight.targetDistance)
            scores.append(Flight.score(length(SIMD2(d.x, d.y))))
        }
        print("CLUMSY", scores); XCTAssertGreaterThan(Double(scores.reduce(0, +)) / 20, 7)
    }
    func testTrackpad() {
        var p = PointerArchery()
        XCTAssertEqual(p.update(time: 0, aim: .zero, pressed: false).state, .aiming)
        _ = p.update(time: 1, aim: .zero, pressed: true)
        XCTAssertEqual(p.update(time: 1.5, aim: .zero, pressed: true).draw, 0.5, accuracy: 0.001)
        let shot = p.update(time: 1.6, aim: .zero, pressed: false)
        XCTAssertEqual(shot.shotPower ?? 0, 0.6, accuracy: 0.001); XCTAssertEqual(shot.state, .released)
        XCTAssertNil(p.update(time: 1.7, aim: .zero, pressed: false).shotPower)
        _ = p.update(time: 3, aim: .zero, pressed: true)
        XCTAssertNil(p.update(time: 3.1, aim: .zero, pressed: false).shotPower, "a quick click doesn't shoot")
    }

    // MARK: Aim

    func testSwayingWithTheWholeBodyHardlyMovesTheAim() {
        var r = Rig(); r.show(open, 1.5); var worst = 0.0
        for i in 0..<150 { r.sway = CGPoint(x: 0.06 * sin(Double(i) * 0.08), y: 0); r.step(open); worst = max(worst, abs(r.last.aim.x)) }
        XCTAssertLessThan(worst, 0.09)
    }
    func testTremblingHandAimsSteadily() {
        var r = Rig(); r.noise = 0.008; r.show(open, 1); r.show(fist, 1.5); var xs: [Double] = []
        for _ in 0..<90 { r.step(fist); xs.append(r.last.aim.x) }
        XCTAssertLessThan(xs.max()! - xs.min()!, 0.02)
    }
    func testShotGoesWhereTheHandPointedBeforeOpening() {
        var r = Rig(); r.show(open, 1); r.show(fist, 1.4); let before = r.last.aim
        r.at.x = 0.62     // the hand jumps as it opens
        for _ in 0..<30 where r.shots.isEmpty { r.step(open) }
        XCTAssertEqual(r.last.aim.x, before.x, accuracy: 0.02)
    }
    func testHandReachesEveryEdge() {
        for (v, a) in [(0.97, 1.0), (0.03, -1)] {
            var r = Rig(); r.show(open, 1); r.at = CGPoint(x: v, y: v); r.show(open, 1.5)
            XCTAssertEqual(r.last.aim.x, a, accuracy: 0.03); XCTAssertEqual(r.last.aim.y, a, accuracy: 0.03)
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
