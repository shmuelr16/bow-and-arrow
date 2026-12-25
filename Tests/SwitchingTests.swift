import XCTest

final class SwitchingTests: XCTestCase {
    func testFastSwitchingEndsAsLastWished() {
        for last in [true, false] {
            let queue = DispatchQueue(label: "test"); var on = false, heard = 0
            let s = LatestSwitch(queue: queue) { Thread.sleep(forTimeInterval: 0.002); on = $0 }
            for i in 0..<41 { s.set((i % 2 == 0) == last) { _ in heard += 1 }; if i % 7 == 0 { Thread.sleep(forTimeInterval: 0.003) } }
            let done = expectation(description: "done"); queue.async { DispatchQueue.main.async { DispatchQueue.main.async { done.fulfill() } } }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(on, last); XCTAssertEqual(heard, 1, "only the newest wish is answered")
        }
    }
    func testAProblemIsReported() {
        struct Broken: Error {}
        let s = LatestSwitch(queue: DispatchQueue(label: "test")) { _ in throw Broken() }, told = expectation(description: "told")
        s.set(true) { XCTAssertTrue($0 is Broken); told.fulfill() }; wait(for: [told], timeout: 5)
    }
    func testOnlyArrowsThatLeaveAreCounted() {
        var c = ShotCounter(), a = ArcheryOutput(state: .released, shotPower: 0.8)
        c.count(&a) { _ in false }; XCTAssertEqual(c.shots, 0); XCTAssertNil(c.lastPower); XCTAssertNil(a.shotPower, "the guide must not count it either")
        a.shotPower = 0.8; c.count(&a) { _ in true }; XCTAssertEqual(c.shots, 1); XCTAssertEqual(c.lastPower, 0.8)
        a.shotPower = nil; c.count(&a) { _ in XCTFail("no shot"); return true }; XCTAssertEqual(c.shots, 1)
    }
}
