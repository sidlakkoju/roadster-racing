import Foundation
import XCTest
@testable import Screens

final class PadLayoutTests: XCTestCase {
    /// iPad 7 to 9, iPad mini, 11-inch and 13-inch iPads.
    private let sizes = [CGSize(width: 1080, height: 810), CGSize(width: 1133, height: 744),
                         CGSize(width: 1194, height: 834), CGSize(width: 1376, height: 1032)]

    private func layouts() -> [PadLayout] {
        sizes.flatMap { size in
            [0, 0.3, 0.6, 1].flatMap { left in
                [0, 0.6, 1].map { PadLayout(size: size, left: left, right: $0) }
            }
        }
    }

    func testOnlyLargeScreensUseIt() {
        for size in sizes { XCTAssertTrue(PadLayout.fits(size)) }
        XCTAssertFalse(PadLayout.fits(CGSize(width: 956, height: 440)))
        XCTAssertFalse(PadLayout.fits(CGSize(width: 1376, height: 500)))
        XCTAssertFalse(PadLayout.fits(CGSize(width: 688, height: 1032)))
    }

    func testControlsStayOnScreenAndApart() {
        for l in layouts() {
            let screen = CGRect(origin: .zero, size: l.size)
            let driving = [l.brake, l.lookBack, l.pause, l.jets, l.throttle, l.lookAround, l.rewind, l.view, l.stick, l.center]
            let menu = [l.arrowPad, l.actions, l.shortcuts]
            for rects in [driving, menu] {
                for (i, a) in rects.enumerated() {
                    XCTAssertTrue(screen.contains(a), "\(a) leaves \(l)")
                    for b in rects.dropFirst(i + 1) { XCTAssertFalse(a.intersects(b), "\(a) covers \(b) in \(l)") }
                }
            }
        }
    }

    func testEveryDrivingControlIsWithinReachOfItsThumb() {
        for l in layouts() {
            for r in [l.brake, l.lookBack, l.pause, l.jets] { XCTAssertLessThan(r.midX, 290) }
            for r in [l.throttle, l.lookAround, l.rewind, l.view, l.stick] { XCTAssertLessThan(l.size.width - r.midX, 290) }
        }
    }

    func testPedalMovesToTheThumb() {
        var l = PadLayout(size: sizes[2])
        l.right = l.grip(at: 400)
        XCTAssertEqual(l.throttle.midY, 400, accuracy: 0.01)
        XCTAssertEqual(l.brake.midY, 834 * 0.6, accuracy: 0.01)
    }
}
