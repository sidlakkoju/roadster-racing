import XCTest
@testable import Screens

final class ArrowTrackerTests: XCTestCase {
    private let center = SIMD2(150.0, 150.0)

    func testAnywhereOnASidePressesItsArrow() {
        let spots: [(SIMD2<Double>, ArrowTracker.Arrow)] = [
            (SIMD2(150, 100), .up), (SIMD2(150, 5), .up), (SIMD2(200, 40), .up),
            (SIMD2(150, 200), .down), (SIMD2(90, 280), .down),
            (SIMD2(100, 150), .left), (SIMD2(2, 210), .left),
            (SIMD2(200, 150), .right), (SIMD2(298, 90), .right),
        ]
        for (point, arrow) in spots {
            var pad = ArrowTracker()
            XCTAssertEqual(pad.down(at: point, center: center), arrow, "\(point)")
            XCTAssertEqual(pad.held, arrow)
        }
    }

    func testTheMiddleWaitsForASwipe() {
        var pad = ArrowTracker()
        XCTAssertNil(pad.down(at: SIMD2(160, 145), center: center))
        XCTAssertNil(pad.move(to: SIMD2(160, 155)), "a resting thumb is no swipe")
        XCTAssertEqual(pad.move(to: SIMD2(162, 170)), .down)
        XCTAssertNil(pad.move(to: SIMD2(162, 190)), "one swipe is one press, then it repeats")
        pad.up()
        XCTAssertNil(pad.held)
    }

    func testSlidingChangesTheArrowOnce() {
        var pad = ArrowTracker()
        XCTAssertEqual(pad.down(at: SIMD2(150, 80), center: center), .up)
        XCTAssertNil(pad.move(to: SIMD2(150, 145)), "crossing the middle keeps it")
        XCTAssertEqual(pad.move(to: SIMD2(150, 210)), .down)
        XCTAssertNil(pad.move(to: SIMD2(205, 208)), "a thumb near the diagonal doesn't flicker")
        XCTAssertEqual(pad.move(to: SIMD2(240, 180)), .right)
        XCTAssertNil(pad.move(to: SIMD2(208, 205)))
    }

    func testAHeldArrowRepeatsSlowlyThenFaster() {
        XCTAssertEqual(ArrowTracker.delay(after: 0), 400)
        XCTAssertGreaterThan(ArrowTracker.delay(after: 1), ArrowTracker.delay(after: 20))
    }
}
