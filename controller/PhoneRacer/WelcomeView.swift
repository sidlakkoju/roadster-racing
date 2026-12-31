import SwiftUI

enum AppLinks {
    static let game = URL(string: "https://sidlakkoju.github.io/roadster-racing/")!
    static let privacy = URL(string: "https://sidlakkoju.github.io/roadster-racing/privacy/")!
    static let support = URL(string: "https://sidlakkoju.github.io/roadster-racing/support/")!

    /// An email to support that already names the app and device. The player sees it before sending.
    @MainActor static var email: URL {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = "roadsterracing.support@gmail.com"
        parts.queryItems = [
            URLQueryItem(name: "subject", value: "Roadster Racing Controller support"),
            URLQueryItem(name: "body", value: "What happened?\n\n\n\nApp: Roadster Racing Controller \(version)\nDevice: \(model), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"),
        ]
        return parts.url!
    }
}

/// What the app shows until it is paired. Without a game to steer, the driving
/// controls say nothing about what the app is for or where the pairing code comes from.
struct WelcomeView: View {
    let haptics: HapticsPlayer
    let onScan: () -> Void
    let onSkip: () -> Void

    var body: some View {
        GeometryReader { geo in
            let pad = PadLayout.fits(geo.size)
            let scale: CGFloat = pad ? 1.45 : min(1, geo.size.height / 370)
            HStack(alignment: .center, spacing: (pad ? 56 : 32) * scale) {
                intro(scale)
                    .accessibilityElement(children: .contain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                steps(scale)
                    .accessibilityElement(children: .contain)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 820 * scale)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .background {
            RadialGradient(colors: [Color(white: 0.114), Gr.ground], center: UnitPoint(x: 0.5, y: 0.3), startRadius: 0, endRadius: 700)
                .background(Gr.ground)
                .ignoresSafeArea()
        }
    }

    private func intro(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * k) {
            Text("ROADSTER RACING CONTROLLER")
                .font(Gr.mono(11 * k))
                .tracking(1.2 * k)
                .foregroundStyle(Gr.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("TILT TO STEER A RACE ON YOUR COMPUTER")
                .font(Gr.display(28 * k))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Roadster Racing is a free game for your computer. No\u{00A0}account needed.")
                .font(Gr.title(14 * k, heavy: false))
                .foregroundStyle(Gr.soft)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18 * k) {
                Button {
                    haptics.tap()
                    onSkip()
                } label: {
                    footer("LOOK AROUND FIRST", k)
                }
                Link(destination: AppLinks.privacy) {
                    footer("PRIVACY", k)
                }
            }
            .buttonStyle(GrPress(scale: 0.95))
        }
    }

    private func footer(_ title: String, _ k: CGFloat) -> some View {
        Text(title)
            .font(Gr.mono(11 * k))
            .tracking(0.8 * k)
            .underline()
            .foregroundStyle(Gr.dim)
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private func steps(_ k: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 16 * k) {
            step(1, "On your computer, download Roadster Racing or play online\u{00A0}at", k) {
                HStack(spacing: 8 * k) {
                    Link(destination: AppLinks.game) {
                        Text("sidlakkoju.github.io/\u{200B}roadster\u{2060}-\u{2060}racing")
                            .font(Gr.mono(12 * k))
                            .underline()
                            .foregroundStyle(Gr.amber)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("sidlakkoju.github.io/roadster-racing")
                    .accessibilityHint("Opens in your browser")
                    Spacer(minLength: 0)
                    ShareLink(item: AppLinks.game) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15 * k, weight: .bold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Send the link to your computer")
                }
                .padding(.bottom, -6 * k)
            }
            step(2, "Click Pair phone at the top of the game", k) { EmptyView() }
            step(3, "Scan the code it shows", k) { EmptyView() }
            Button {
                haptics.tap()
                onScan()
            } label: {
                HStack(spacing: 10 * k) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 19 * k, weight: .bold))
                    Text("SCAN PAIRING CODE")
                        .font(Gr.display(17 * k))
                }
                .foregroundStyle(Gr.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 52 * k)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Gr.amber))
                .contentShape(Rectangle())
            }
            .buttonStyle(GrPress(scale: 0.96))
        }
        .padding(20 * k)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.118)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Gr.hairline))
    }

    private func step(_ number: Int, _ title: String, _ k: CGFloat, @ViewBuilder detail: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12 * k) {
            Text("\(number)")
                .font(Gr.display(13 * k))
                .foregroundStyle(Gr.ink)
                .frame(width: 24 * k, height: 24 * k)
                .background(Circle().fill(Gr.cream))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2 * k) {
                Text(title)
                    .font(Gr.title(15 * k, heavy: false))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 24 * k)
                detail()
            }
        }
        .accessibilityElement(children: .contain)
    }
}
