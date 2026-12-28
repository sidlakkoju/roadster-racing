import SwiftUI
import UIKit

struct PedalStrip: UIViewRepresentable {
    enum Kind {
        case brake, throttle

        var colors: [UIColor] {
            switch self {
            case .brake: return [UIColor(red: 1, green: 0.416, blue: 0.361, alpha: 1), UIColor(red: 0.851, green: 0.157, blue: 0.114, alpha: 1)]
            case .throttle: return [UIColor(red: 1, green: 0.835, blue: 0.42, alpha: 1), UIColor(red: 1, green: 0.69, blue: 0, alpha: 1)]
            }
        }

        var title: String {
            switch self {
            case .brake: return "BRAKE"
            case .throttle: return "THROTTLE"
            }
        }
    }

    let kind: Kind
    var visual: UIEdgeInsets = .zero
    let onChange: (Float) -> Void
    /// Set on iPads. A thumb that lands above or below the pedal calls it with its height, and
    /// it answers with the pedal's new insets. The travel is then the drawn pedal, not the
    /// whole strip, which is far taller than a thumb can cover.
    var onGrip: ((CGFloat) -> UIEdgeInsets)?

    func makeUIView(context: Context) -> PedalStripView {
        PedalStripView(kind: kind, onChange: onChange)
    }

    func updateUIView(_ uiView: PedalStripView, context: Context) {
        uiView.onGrip = onGrip
        if uiView.visual != visual {
            uiView.visual = visual
            uiView.setNeedsLayout()
        }
    }
}

final class PedalStripView: UIView {
    private let kind: PedalStrip.Kind
    private let onChange: (Float) -> Void
    private let fill = CAGradientLayer()
    private let track = CALayer()
    private let number = UILabel()
    private let label = UILabel()
    private var active = Set<UITouch>()
    private var gripping: UITouch?
    private var gripShift: CGFloat = 0
    private var value: Float = 0
    private let updates = DriveUpdates()
    var visual: UIEdgeInsets = .zero
    var onGrip: ((CGFloat) -> UIEdgeInsets)?
    /// How far past the pedal a thumb still counts as on it.
    private static let slop: CGFloat = 30
    /// The edge of the screen, where the hand that holds an iPad can rest.
    private static let palm: CGFloat = 24

    init(kind: PedalStrip.Kind, onChange: @escaping (Float) -> Void) {
        self.kind = kind
        self.onChange = onChange
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        track.backgroundColor = UIColor(white: 0.114, alpha: 1).cgColor
        track.cornerRadius = 30
        track.cornerCurve = .continuous
        track.masksToBounds = true
        fill.colors = kind.colors.map(\.cgColor)
        fill.startPoint = CGPoint(x: 0.5, y: 0)
        fill.endPoint = CGPoint(x: 0.5, y: 1)
        fill.isHidden = true
        layer.addSublayer(track)
        track.addSublayer(fill)
        number.font = UIFont(name: Gr.displayName, size: 40) ?? .monospacedDigitSystemFont(ofSize: 40, weight: .bold)
        number.adjustsFontSizeToFitWidth = true
        number.minimumScaleFactor = 0.6
        number.textAlignment = .center
        number.text = "0%"
        label.text = kind.title
        label.font = UIFont(name: "JetBrainsMono-Bold", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .bold)
        label.textAlignment = .center
        label.attributedText = NSAttributedString(string: kind.title, attributes: [.kern: 2])
        addSubview(number)
        addSubview(label)
        isAccessibilityElement = true
        accessibilityLabel = kind == .brake ? "Brake" : "Throttle"
        accessibilityTraits = .allowsDirectInteraction
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    static let fullTravel: CGFloat = 0.75
    static let restZone: CGFloat = 0.1

    private var travel: CGRect {
        let area = onGrip == nil ? bounds : trackFrame
        let bottom = area.maxY - area.height * Self.restZone
        let top = area.maxY - area.height * Self.fullTravel
        return CGRect(x: area.minX, y: top, width: area.width, height: bottom - top)
    }

    private var trackFrame: CGRect {
        bounds.inset(by: visual)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = trackFrame
        track.frame = t
        number.frame = CGRect(x: t.minX, y: t.minY + 14, width: t.width, height: 50)
        label.frame = CGRect(x: t.minX, y: t.maxY - 34, width: t.width, height: 20)
        layoutFill()
        CATransaction.commit()
    }

    private func layoutFill() {
        let t = trackFrame
        guard value > 0 else {
            fill.isHidden = true
            return
        }
        let travelTop = travel.maxY - travel.height * CGFloat(value)
        let top = min(max(travelTop - t.minY, 0), t.height)
        fill.isHidden = false
        fill.frame = CGRect(x: 0, y: top, width: t.width, height: t.height - top)
    }

    private func applyColors() {
        let ink = UIColor(red: 0.1, green: 0.07, blue: 0.024, alpha: 1)
        switch kind {
        case .brake:
            number.textColor = value > 0.75 ? .white : UIColor(white: 1, alpha: 0.85)
            label.textColor = .white
        case .throttle:
            number.textColor = value > 0.75 ? ink : UIColor(white: 1, alpha: 0.85)
            label.textColor = value > 0.1 ? ink : .white
        }
    }

    /// Moves the pedal to a thumb that lands outside it. False for a touch to ignore.
    private func reach(_ touch: UITouch) -> Bool {
        guard let onGrip else { return true }
        let p = touch.location(in: self)
        let pedal = trackFrame
        if p.y > pedal.minY - Self.slop && p.y < pedal.maxY + Self.slop { return true }
        let edge = kind == .brake ? p.x : bounds.width - p.x
        guard active.isEmpty, edge > Self.palm else { return false }
        visual = onGrip(p.y)
        gripping = touch
        gripShift = trackFrame.midY - p.y
        setNeedsLayout()
        return true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches where reach(touch) { active.insert(touch) }
        update(touches, event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        update(touches, event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        lift(touches)
        update(touches, event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        lift(touches)
        update(touches, event)
    }

    private func lift(_ touches: Set<UITouch>) {
        active.subtract(touches)
        if let gripping, touches.contains(gripping) { self.gripping = nil }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { updates.stop() }
    }

    private func update(_ touches: Set<UITouch>, _ event: UIEvent?) {
        let range = travel
        var next: CGFloat = 0
        for touch in active {
            let y = TouchTime.newest(touch, event).location(in: self).y + (touch === gripping ? gripShift : 0)
            next = max(next, (range.maxY - y) / range.height)
        }
        value = Float(min(max(next, 0), 1))
        TouchTime.during(touches, event) { onChange(value) }
        updates.touched(holding: !active.isEmpty)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutFill()
        CATransaction.commit()
        number.text = "\(Int((value * 100).rounded()))%"
        applyColors()
    }
}
