/// Turns one thumb on the arrow pad into arrows, without looking down.
///
/// A touch away from the middle presses the arrow on that side at once. A touch in the
/// middle waits for a swipe. Either way the thumb can slide on to another arrow without
/// lifting.
struct ArrowTracker: Equatable {
    enum Arrow: String, CaseIterable {
        case up, down, left, right
    }

    private(set) var held: Arrow?
    private var origin = SIMD2<Double>.zero
    private var reach = 0.0

    /// Closer to the pad's middle than this is no arrow.
    static let middle = 26.0
    static let swipe = 18.0
    /// How much further along the other axis the thumb has to be to leave the held arrow.
    static let stick = 1.35

    /// Returns the arrow to press, if any. `center` is the middle of the pad.
    mutating func down(at point: SIMD2<Double>, center: SIMD2<Double>) -> Arrow? {
        held = nil
        let offset = point - center
        guard Self.length(offset) >= Self.middle else {
            origin = point
            reach = Self.swipe
            return nil
        }
        origin = center
        reach = Self.middle
        held = Self.arrow(offset, keeping: nil)
        return held
    }

    /// Returns the arrow to press when it changes.
    mutating func move(to point: SIMD2<Double>) -> Arrow? {
        let offset = point - origin
        guard Self.length(offset) >= reach else { return nil }
        let next = Self.arrow(offset, keeping: held)
        guard next != held else { return nil }
        held = next
        return next
    }

    mutating func up() {
        held = nil
    }

    /// Milliseconds until a held arrow repeats, after `count` repeats: slow enough to stop on
    /// the next row, then faster for long lists and sliders.
    static func delay(after count: Int) -> Int {
        count == 0 ? 400 : count < 8 ? 130 : 60
    }

    private static func length(_ v: SIMD2<Double>) -> Double {
        (v.x * v.x + v.y * v.y).squareRoot()
    }

    private static func arrow(_ v: SIMD2<Double>, keeping held: Arrow?) -> Arrow {
        var across = abs(v.x)
        var along = abs(v.y)
        if held == .left || held == .right { across *= stick }
        if held == .up || held == .down { along *= stick }
        return across > along ? (v.x < 0 ? .left : .right) : (v.y < 0 ? .up : .down)
    }
}
