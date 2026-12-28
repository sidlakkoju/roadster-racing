import SwiftUI
import UIKit

/// The arrows of the menu pad. The whole view takes the thumb, not only the drawn arrows,
/// because the player is looking at the game.
struct ArrowPad: View {
    /// `held` is true for the repeats of an arrow that stays pressed.
    let onArrow: (_ direction: String, _ held: Bool) -> Void
    /// Set on iPads: where the arrows go inside the view. The rest of the view still takes the
    /// thumb, and a touch above or below them calls `onGrip` to bring them there.
    var arrows: CGRect?
    var onGrip: ((CGFloat) -> Void)?
    @State private var pressed: ArrowTracker.Arrow?
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let area = arrows ?? CGRect(origin: .zero, size: geo.size)
            let unit = min(112, min(area.width, area.height) / 3.1)
            ZStack {
                RoundedRectangle(cornerRadius: unit * 0.34)
                    .fill(Gr.well)
                    .frame(width: unit * 3.1, height: unit * 3.1)
                ForEach(ArrowTracker.Arrow.allCases, id: \.self) { arrow in
                    key(arrow, unit)
                        .offset(x: unit * (arrow == .left ? -1 : arrow == .right ? 1 : 0),
                                y: unit * (arrow == .up ? -1 : arrow == .down ? 1 : 0))
                }
                Circle().fill(Gr.leader).frame(width: unit * 0.16)
            }
            .position(x: area.midX, y: area.midY)
            .overlay { ArrowTouch(area: area, onGrip: onGrip) { change(to: $0) } }
        }
        .onDisappear { stop() }
        .accessibilityElement(children: .contain)
    }

    private func key(_ arrow: ArrowTracker.Arrow, _ unit: CGFloat) -> some View {
        let on = pressed == arrow
        return Image(systemName: "chevron." + arrow.rawValue)
            .font(.system(size: unit * 0.38, weight: .heavy))
            .foregroundStyle(on ? Gr.ink : .white)
            .frame(width: unit * 0.96, height: unit * 0.96)
            .background(on ? Gr.amber : Gr.tile, in: RoundedRectangle(cornerRadius: unit * 0.2))
            .scaleEffect(on ? 0.95 : 1)
            .animation(Gr.snap, value: on)
            .accessibilityElement()
            .accessibilityLabel(Text(arrow.rawValue.capitalized))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onArrow(arrow.rawValue, false) }
    }

    private func change(to arrow: ArrowTracker.Arrow?) {
        stop()
        guard let arrow else { return }
        pressed = arrow
        onArrow(arrow.rawValue, false)
        repeating = Task {
            var count = 0
            while true {
                try? await Task.sleep(for: .milliseconds(ArrowTracker.delay(after: count)))
                guard !Task.isCancelled else { return }
                onArrow(arrow.rawValue, true)
                count += 1
            }
        }
    }

    private func stop() {
        repeating?.cancel()
        repeating = nil
        pressed = nil
    }
}

private struct ArrowTouch: UIViewRepresentable {
    let area: CGRect
    let onGrip: ((CGFloat) -> Void)?
    /// The arrow under the thumb when it changes, nil once it lifts.
    let onChange: (ArrowTracker.Arrow?) -> Void

    func makeUIView(context: Context) -> ArrowTouchView { ArrowTouchView(onChange: onChange) }

    func updateUIView(_ view: ArrowTouchView, context: Context) {
        view.onChange = onChange
        view.area = area
        view.onGrip = onGrip
    }
}

private final class ArrowTouchView: UIView {
    var onChange: (ArrowTracker.Arrow?) -> Void
    var area: CGRect = .zero
    var onGrip: ((CGFloat) -> Void)?
    private var tracker = ArrowTracker()
    private var thumb: UITouch?

    init(onChange: @escaping (ArrowTracker.Arrow?) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard thumb == nil, let touch = touches.first else { return }
        thumb = touch
        let p = point(touch)
        var center = SIMD2<Double>(area.midX, area.midY)
        if let onGrip, abs(p.y - center.y) > area.height / 2 + 20 {
            onGrip(p.y)
            center = p // The arrows are under the thumb now, which picks one by swiping.
        }
        if let arrow = tracker.down(at: p, center: center) { onChange(arrow) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let thumb, touches.contains(thumb) else { return }
        if let arrow = tracker.move(to: point(thumb)) { onChange(arrow) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, let thumb { lift([thumb]) }
    }

    private func lift(_ touches: Set<UITouch>) {
        guard let thumb, touches.contains(thumb) else { return }
        self.thumb = nil
        tracker.up()
        onChange(nil)
    }

    private func point(_ touch: UITouch) -> SIMD2<Double> {
        let p = touch.location(in: self)
        return SIMD2(p.x, p.y)
    }
}
