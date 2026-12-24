import XCTest
#if SWIFT_PACKAGE
@testable import Core
#endif
import simd

final class RangeTests: XCTestCase {
    // MARK: Hands really touch what they hold

    func testBowHandTouchesTheHandleWithoutGoingThroughIt() {
        let g = Grip.handle(radius: 0.0155)
        for f in 0..<5 {
            let bones = Grip.chain(f, g.shape), gaps = (0..<3).map { Grip.gap(f, $0, bones, g.center, 0.0155) }
            XCTAssertLessThan(gaps.min()!, 0.002, "finger \(f) must touch"); XCTAssertGreaterThan(gaps.min()!, -0.0025, "finger \(f) must not go through")
        }
    }
    func testThreeFingersTouchTheString() {
        let g = Grip.string(radius: 0.0013)
        for f in 1...3 {
            let bones = Grip.chain(f, g.shape), gap = (0..<3).map { Grip.gap(f, $0, bones, g.center, 0.0013) }.min()!
            XCTAssertEqual(gap, 0, accuracy: 0.0015, "finger \(f)")
        }
    }
    func testShortChainMatchesTheFullSkeleton() {
        var s = HandShape(); s.flex[2] = V3(0.4, 1.1, 0.5); s.spread[2] = 0.1; s.flex[0] = V3(0.3, 0.5, 0.2); s.thumbRoll = 0.4
        let w = HandRig.worlds(s)
        for f in [0, 2] { for k in 0..<3 { XCTAssertLessThan(distance(Grip.chain(f, s)[k].columns.3, w[HandRig.bone(f, k)].columns.3), 0.0001) } }
    }

    // MARK: Bow

    func testStringKeepsItsLengthWhenPulled() {
        func length(_ d: Float) -> Float {
            let up = BowShape.limb(BowShape.bend(draw: d, upper: true)).last!, low = BowShape.limb(BowShape.bend(draw: d, upper: false)).last!, z = BowShape.braceZ + d * BowShape.travel
            return distance(up, SIMD2(BowShape.nockY + BowShape.above, z)) + distance(low, SIMD2(BowShape.below - BowShape.nockY, z))
        }
        for d in [Float(0.25), 0.5, 1] { XCTAssertEqual(length(d), length(0), accuracy: 0.0005) }
    }
    func testPullingBendsTheLimbsMoreAndMore() {
        let b = [Float(0), 0.3, 0.6, 1].map { BowShape.bend(draw: $0, upper: true) }
        XCTAssertEqual(b[0], 0, accuracy: 0.001); XCTAssertEqual(b, b.sorted()); XCTAssertGreaterThan(b[3], 0.02); XCTAssertLessThan(b[3], 0.11)
    }

    // MARK: Arrow

    private let target = V3(0, 1.55, -8.5)
    private func fly(_ power: Float, at p: V3, dt: Float = 1 / 60) -> Flight { var f = Flight(from: V3(0.07, 1.44, -0.9), toward: p, power: power); for _ in 0..<600 where f.end == nil { f.step(dt, marks: [Mark(id: 0, kind: .round, home: target, radius: 0.8)], time: 0) }; return f }
    func testFullPowerHitsWhereItAims() {
        XCTAssertEqual(fly(1, at: target).end, .target(id: 0, score: 10)); XCTAssertLessThan(distance(fly(1, at: target).position, target), 0.03)
    }
    func testWeakShotDropsLower() { XCTAssertLessThan(fly(0.3, at: target).position.y, fly(1, at: target).position.y - 0.1) }
    func testMissing() { XCTAssertEqual(fly(1, at: target + V3(1.2, 0, 0)).end, .missed); XCTAssertEqual(fly(1, at: target - V3(0, 1.2, 0)).end, .missed) }
    func testSlowFramesDoNotChangeTheHit() { XCTAssertLessThan(distance(fly(0.7, at: target, dt: 1 / 12).position, fly(0.7, at: target, dt: 1 / 120).position), 0.02) }
    func testRings() { XCTAssertEqual([0, 0.09, 0.11, 0.99, 1.01].map { Flight.score($0) }, [10, 10, 9, 1, 0]) }

    // MARK: Sight

    func testStraightAheadIsTheMiddleOfTheScreen() {
        let p = Sight.screen(.zero, CGSize(width: 1200, height: 750)); XCTAssertEqual(p.x, 600, accuracy: 0.01); XCTAssertEqual(p.y, 375, accuracy: 0.01)
    }
    func testSightGoesUnderThePointer() {
        let size = CGSize(width: 1200, height: 750)
        for p in [CGPoint(x: 600, y: 375), CGPoint(x: 700, y: 330), CGPoint(x: 520, y: 430)] { let q = Sight.screen(Sight.aim(at: p, size), size); XCTAssertEqual(q.x, p.x, accuracy: 1.5); XCTAssertEqual(q.y, p.y, accuracy: 1.5) }
    }
}
