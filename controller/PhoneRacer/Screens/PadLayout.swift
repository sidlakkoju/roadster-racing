import CoreGraphics
import Foundation

/// Where the controls go on an iPad, held by its sides with both hands.
///
/// Sizes are fixed in points, so they stay thumb-sized on every iPad instead of growing with
/// the screen. Each hand has a cluster at its edge, centered on that hand's grip: a fraction
/// of the screen's height that moves to wherever the thumb lands.
struct PadLayout: Equatable {
    static let side: CGFloat = 20
    static let gap: CGFloat = 12
    static let bottom: CGFloat = 28
    static let column: CGFloat = 170
    static let inner: CGFloat = 160
    static let topRow: CGFloat = 88
    static let pedal: CGFloat = 300
    static let menuHeight: CGFloat = 320
    static let arrows: CGFloat = 310
    static let defaultGrip = 0.6

    let size: CGSize
    var left = PadLayout.defaultGrip
    var right = PadLayout.defaultGrip

    /// Phones and small iPad windows keep the phone layout.
    static func fits(_ size: CGSize) -> Bool {
        size.width >= 1000 && size.height >= 650
    }

    // MARK: Driving

    /// The middle of a pedal, kept low enough for the buttons above it.
    private func pedalY(_ grip: Double) -> CGFloat {
        let half = Self.pedal / 2
        return clamp(grip, Self.side + Self.topRow + Self.gap + half, size.height - Self.bottom - half)
    }

    private func leftRect(_ x: CGFloat, _ width: CGFloat, _ y: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: x, y: pedalY(left) - Self.pedal / 2 + y, width: width, height: height)
    }

    /// `x` is the distance from the right edge of the screen.
    private func rightRect(_ x: CGFloat, _ width: CGFloat, _ y: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: size.width - x - width, y: pedalY(right) - Self.pedal / 2 + y, width: width, height: height)
    }

    private var innerX: CGFloat { Self.side + Self.column + Self.gap }
    private var above: CGFloat { -Self.gap - Self.topRow }

    var brake: CGRect { leftRect(Self.side, Self.column, 0, Self.pedal) }
    var lookBack: CGRect { leftRect(Self.side, Self.column, above, Self.topRow) }
    var pause: CGRect { leftRect(innerX, Self.inner, above, Self.topRow) }
    var jets: CGRect { leftRect(innerX, Self.inner, 0, Self.pedal) }

    var throttle: CGRect { rightRect(Self.side, Self.column, 0, Self.pedal) }
    var lookAround: CGRect { rightRect(Self.side, Self.column, above, Self.topRow) }
    var rewind: CGRect { rightRect(innerX, Self.inner, above, Self.topRow) }
    var view: CGRect { rightRect(innerX, Self.inner, 0, Self.pedal - Self.inner - Self.gap) }
    var stick: CGRect { rightRect(innerX, Self.inner, Self.pedal - Self.inner, Self.inner) }

    var lockTarget: CGRect {
        CGRect(x: lookAround.midX - 29, y: lookAround.maxY + 50, width: 58, height: 58)
    }

    /// Between the two clusters, for what the thumbs don't need.
    var center: CGRect {
        let x = innerX + Self.inner + 16
        return CGRect(x: x, y: 40, width: size.width - 2 * x, height: size.height - 40 - Self.bottom)
    }

    // MARK: Menus

    private func menuY(_ grip: Double) -> CGFloat {
        clamp(grip, Self.side + Self.menuHeight / 2, size.height - Self.bottom - Self.menuHeight / 2)
    }

    var arrowPad: CGRect {
        CGRect(x: Self.side, y: menuY(left) - Self.arrows / 2, width: Self.arrows, height: Self.arrows)
    }

    /// Select and Back, one above the other.
    var actions: CGRect {
        let width: CGFloat = 200
        return CGRect(x: size.width - Self.side - width, y: menuY(right) - Self.menuHeight / 2,
                      width: width, height: Self.menuHeight)
    }

    var shortcuts: CGRect {
        CGRect(x: actions.minX - Self.gap - Self.inner, y: actions.minY, width: Self.inner, height: actions.height)
    }

    // MARK: Grip

    /// The grip that puts a hand's cluster at a thumb.
    func grip(at y: CGFloat) -> Double {
        Double(min(max(y / max(size.height, 1), 0), 1))
    }

    private func clamp(_ grip: Double, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(CGFloat(grip) * size.height, low), max(low, high))
    }
}
