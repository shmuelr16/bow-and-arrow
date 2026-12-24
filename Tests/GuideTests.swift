import XCTest
#if SWIFT_PACKAGE
@testable import Core
#endif

final class GuideTests: XCTestCase {
    private func feed(_ g: inout Guide, _ state: ShotState, ready: Bool = true, shot: Double? = nil, from: Double, seconds: Double = 1) {
        for i in 0...Int(seconds * 30) { g.update(ArcheryOutput(state: state, ready: ready, shotPower: shot), time: from + Double(i) / 30) }
    }
    func testAWholeFirstShot() {
        var g = Guide(); feed(&g, .searching, ready: false, from: 0); XCTAssertEqual(g.step, .raise)
        feed(&g, .aiming, from: 2); XCTAssertEqual(g.step, .draw)
        feed(&g, .drawing, from: 4); XCTAssertEqual(g.step, .shoot)
        g.update(ArcheryOutput(state: .released, ready: true, shotPower: 1), time: 6); XCTAssertEqual(g.step, .done)
        feed(&g, .searching, from: 7); XCTAssertEqual(g.step, .done)
    }
    func testAHandPassingByOrAFistDoesNotCount() {
        var g = Guide(); feed(&g, .aiming, from: 0, seconds: 0.5); feed(&g, .searching, from: 0.6, seconds: 0.2); feed(&g, .aiming, from: 1, seconds: 0.5); XCTAssertEqual(g.step, .raise)
        feed(&g, .aiming, ready: false, from: 2, seconds: 3); XCTAssertEqual(g.step, .raise)
    }
    func testLettingTheBowDownGoesBackToDrawing() {
        var g = Guide(); feed(&g, .aiming, from: 0); feed(&g, .drawing, from: 2); feed(&g, .paused, from: 4); XCTAssertEqual(g.step, .shoot)
        feed(&g, .aiming, from: 6); XCTAssertEqual(g.step, .draw)
    }
}
