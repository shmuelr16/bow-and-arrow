import XCTest
#if SWIFT_PACKAGE
@testable import Core
#endif
import simd

final class GameTests: XCTestCase {
    func testSixtySecondsStartWithTheFirstDrawAndEnd() {
        var g = Game(.sixty); for _ in 0..<300 { g.tick(0.1, paused: false) }
        XCTAssertEqual(g.board.seconds, 60, "waits for the player")
        g.begin(); for _ in 0..<100 { g.tick(0.1, paused: true) }; XCTAssertEqual(g.board.seconds, 60, "stands still while paused")
        g.shoot(); for _ in 0..<605 { g.tick(0.1, paused: false) }
        XCTAssertNil(g.outcome, "an arrow in the air still counts"); g.land(score: 9); XCTAssertEqual(g.outcome, .finished); XCTAssertEqual(g.score, 9); XCTAssertFalse(g.canShoot)
    }
    func testBalloonsComeBackExceptInLevels() {
        var g = Game(.practice); let id = g.marks.first { $0.kind == .balloon }!.id, n = g.marks.count
        g.pop(id); g.pop(id); XCTAssertEqual(g.score, 5, "a balloon counts once"); XCTAssertEqual(g.marks.count, n - 1)
        g.tick(1, paused: false); XCTAssertEqual(g.marks.count, n)
        var l = Game(.levels, level: 1); l.pop(1); l.tick(5, paused: false); XCTAssertEqual(l.marks.count, 3)
    }
    func testNewPracticeBalloonsStayBesideTheTarget() {
        var g = Game(.practice)
        for _ in 0..<60 {
            g.pop(g.marks.last!.id); g.tick(1, paused: false)
            for m in g.marks where m.kind == .balloon { XCTAssertGreaterThan(abs(m.home.x) - m.swing.x - m.radius, 0.8) }
        }
    }
    func testWinningAndLosingALevel() {
        var w = Game(.levels); for _ in 0..<3 { w.shoot(); w.land(score: 9) }; XCTAssertEqual(w.outcome, .won)
        var l = Game(.levels); for _ in 0..<5 { XCTAssertNil(l.outcome); l.shoot(); l.land(score: 1) }; XCTAssertEqual(l.outcome, .lost)
    }
    func testEveryLevelCanBeWonAndEveryTargetCanBeAimedAt() {
        for (i, l) in Level.all.enumerated() {
            let balloons = l.marks.filter { $0.kind == .balloon }.count, rounds = l.marks.count - balloons
            let most = balloons * 5 + (rounds > 0 ? (l.arrows - balloons) * 10 : 0)
            XCTAssertGreaterThanOrEqual(Double(most), Double(l.goal) * 1.05 - 0.01 + (rounds > 0 ? 0 : -2), "level \(i + 1)")
            XCTAssertEqual(Set(l.marks.map(\.id)).count, l.marks.count)
            for m in l.marks { for t in 0..<200 { let a = Sight.aim(toward: m.place(at: Float(t) * 0.1), eye: V3(0, 1.55, 0)); XCTAssertLessThan(abs(a.x), 1, "level \(i + 1)"); XCTAssertLessThan(abs(a.y), 1, "level \(i + 1)") } }
        }
    }
    func testArrowPopsABalloonAndFliesOn() {
        let marks = [Mark(id: 7, kind: .balloon, home: V3(0, 1.5, -5), radius: 0.24), Mark(id: 0, kind: .round, home: V3(0, 1.5, -9), radius: 0.8)]
        var f = Flight(from: V3(0, 1.5, 0), toward: V3(0, 1.5, -9), power: 1); for _ in 0..<60 { f.step(1 / 60, marks: marks, time: 0) }
        XCTAssertEqual(f.popped, [7]); XCTAssertEqual(f.end, .target(id: 0, score: 10))
    }
    func testForetellingMatchesTheFlight() {
        let m = [Mark(id: 0, kind: .round, home: V3(0, 1.5, -9), radius: 0.6, swing: V3(1, 0, 0), pace: 1)]
        var f = Flight(from: V3(0, 1.5, 0), toward: V3(0.3, 1.6, -9), power: 1, wind: 5); let said = f.foretold(marks: m, time: 0.1)
        var t: Float = 0.1; while f.end == nil { f.step(1 / 60, marks: m, time: t); t += 1 / 60 }; XCTAssertEqual(f.end, said)
    }
    func testWindPushesSideways() {
        func x(_ w: Float) -> Float { var f = Flight(from: V3(0, 1.5, 0), toward: V3(0, 1.5, -8.5), power: 1, wind: w); while f.position.z > -8.5 { f.step(1 / 240, marks: [], time: 0) }; return f.position.x }
        XCTAssertGreaterThan(x(8), 0.08); XCTAssertEqual(x(-8), -x(8), accuracy: 0.001)
    }
    func testRecordsKeepTheBestFive() throws {
        var r = Records(); XCTAssertTrue(r.add(sixty: 40)); XCTAssertFalse(r.add(sixty: 30)); for s in [50, 10, 20, 60] { _ = r.add(sixty: s) }
        XCTAssertEqual(r.sixty, [60, 50, 40, 30, 20]); r.won(level: 2); r.won(level: 0); XCTAssertEqual(r.reached, 3)
        XCTAssertEqual(try JSONDecoder().decode(Records.self, from: JSONEncoder().encode(r)), r)
    }
    func testLookingAtAPlaceAndBack() {
        let eye = V3(0, 1.55, 0), p = V3(2, 2.4, -8), d = Sight.turn(Sight.aim(toward: p, eye: eye)).act(V3(0, 0, -1)); XCTAssertLessThan(distance(d, normalize(p - eye)), 0.001)
    }
}
