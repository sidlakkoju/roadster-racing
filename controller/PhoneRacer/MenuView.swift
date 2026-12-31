import SwiftUI
import simd

struct MenuView: View {
    let store: MenuStore
    let tuning: TuningStore
    @State private var lineup = false
    @State private var inspecting = false
    @State private var flyover = false
    let haptics: HapticsPlayer
    let onSettings: () -> Void
    @State private var dialog: TrackDialog?

    private var step: Int {
        store.drawing ? 1 : MenuStore.steps.firstIndex(of: store.state.screen) ?? 0
    }

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets
            let side = max(safe.leading, safe.trailing, 16)
            let top = max(safe.top, 10)
            let bottom = max(safe.bottom, 14)
            let panelWidth = min(320, max(272, geo.size.width * 0.335))
            ZStack(alignment: .topLeading) {
                MenuSceneView(
                    backdrop: backdrop,
                    focusShift: focusShift,
                    fallbackCar: store.car?.model ?? store.catalog.cars.first?.model,
                    onPick: lineup ? choose : nil
                )
                .ignoresSafeArea()
                shade
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                VStack(spacing: 10) {
                    topBar
                    ZStack(alignment: .topLeading) {
                        if store.drawing {
                            DrawView(store: store, sketch: store.sketch, haptics: haptics, panelWidth: panelWidth)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        } else {
                            stepContent(panelWidth: panelWidth)
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .padding(.leading, side)
                .padding(.trailing, side)
                .padding(.top, top)
                .padding(.bottom, bottom)
                .ignoresSafeArea()
                if let dialog {
                    TrackDialogView(dialog: dialog, haptics: haptics) { result in
                        finish(dialog, result)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(5)
                }
            }
            .foregroundStyle(.white)
        }
        .background(Color.black)
        .onChange(of: store.state.screen) { _, _ in
            lineup = false
            flyover = false
        }
        .fullScreenCover(isPresented: $inspecting) {
            TuningView(store: tuning, menu: store)
        }
        .animation(Gr.glide, value: store.state.screen)
        .animation(Gr.spring, value: dialog?.id)
    }

    private var shade: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.45, y: 0.5))
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.22))
            if store.drawing {
                Color.black.opacity(0.35)
            }
        }
    }

    private var focusShift: CGFloat {
        if lineup { return 0 }
        switch store.state.screen {
        case "mode": return 0.55
        case MenuStore.draw: return 0
        default: return 0.42
        }
    }

    private var backdrop: MenuBackdrop {
        let s = store.state
        if !store.drawing && !(s.screen == "track" && flyover) {
            return store.venue(lineup: lineup)
        }
        if let track = store.track, !track.hasModel, track.outline.count >= 3 {
            return .drawn(id: track.id, outline: track.outline, crossings: track.crossings, lighting: s.lighting, dimmed: store.drawing)
        }
        return .track(file: store.track?.model ?? "", lighting: s.lighting, start: store.track?.start, dimmed: store.drawing)
    }

    private func choose(_ id: String) {
        haptics.tap()
        if id != store.state.car { store.set("car", id) }
        lineup = false
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("ROADSTER RACING")
                .font(Gr.display(16))
                .grLegible()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 6)
            stepPicker
            Spacer(minLength: 6)
            lightPicker
            Button {
                haptics.tap()
                onSettings()
            } label: {
                RoundIcon(systemName: "gearshape.fill", size: 32)
            }
            .buttonStyle(GrPress(scale: 0.88))
            .accessibilityLabel("Settings")
        }
        .frame(height: 36)
    }

    private var stepPicker: some View {
        let w: CGFloat = 76
        return HStack(spacing: 0) {
            ForEach(Array(MenuStore.steps.enumerated()), id: \.offset) { i, s in
                Button {
                    guard store.state.screen != s else { return }
                    haptics.tap()
                    store.go(to: s)
                } label: {
                    Text(s.uppercased())
                        .font(Gr.display(13))
                        .foregroundStyle(i == step ? Gr.ink : Color(white: 0.81))
                        .frame(width: w, height: 28)
                        .contentShape(Rectangle())
                        .animation(.easeOut(duration: 0.2), value: step)
                }
                .buttonStyle(GrPress(scale: 0.92))
            }
        }
        .background(alignment: .leading) {
            Capsule()
                .fill(Color.white)
                .frame(width: w, height: 28)
                .offset(x: CGFloat(step) * w)
                .animation(Gr.spring, value: step)
        }
        .padding(2)
        .grGlass(opacity: 0.55)
    }

    private var lightPicker: some View {
        let names = store.catalog.lighting
        let w: CGFloat = 40
        let selected = min(max(store.state.lighting, 0), max(names.count - 1, 0))
        return HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                Button {
                    guard i != store.state.lighting else { return }
                    haptics.tap()
                    store.set("lighting", i)
                } label: {
                    Circle()
                        .fill(Self.lightDot(i))
                        .frame(width: 10, height: 10)
                        .shadow(color: Self.lightDot(i), radius: 4)
                        .frame(width: w, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GrPress(scale: 0.86))
                .accessibilityLabel(name)
            }
        }
        .background(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.92))
                .frame(width: w, height: 28)
                .offset(x: CGFloat(selected) * w)
                .animation(Gr.spring, value: selected)
        }
        .padding(2)
        .grGlass(opacity: 0.55)
    }

    static func lightDot(_ i: Int) -> Color {
        switch i {
        case 0: return Color(red: 1, green: 0.886, blue: 0.478)
        case 1: return Color(red: 1, green: 0.604, blue: 0.235)
        default: return Gr.night
        }
    }

    @ViewBuilder
    private func stepContent(panelWidth: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch store.state.screen {
                case "track":
                    TrackStepPanel(store: store, haptics: haptics)
                case "mode":
                    ModeStepPanel(store: store, haptics: haptics)
                default:
                    if !lineup { CarStepPanel(store: store, haptics: haptics) }
                }
            }
            .frame(width: panelWidth, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 10)
            .padding(.bottom, 58)
            .id("left-\(store.state.screen)")
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity.combined(with: .offset(y: -8))))
            Group {
                switch store.state.screen {
                case "track":
                    TrackHero(store: store, haptics: haptics) { dialog = $0 }
                case "mode":
                    ModeHero(store: store)
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .topTrailing)
            .padding(.top, 8)
            .id("right-\(store.state.screen)")
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity))
            if lineup && step == 0 {
                HStack(spacing: 0) { carButtons }
                    .padding(.top, 5)
            }
            VStack {
                Spacer(minLength: 0)
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom) {
                        if step > 0 {
                            BackButton {
                                haptics.tap()
                                store.back()
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                        }
                        if step == 0 {
                            Button { lineup.toggle() } label: {
                                Text(lineup ? "CLOSE" : "LINEUP").stamp()
                            }
                            if !lineup {
                                carButtons
                                Button { inspecting = true } label: { Text("TUNE ↗").stamp() }
                            }
                        } else if step == 1 {
                            Button { flyover.toggle() } label: {
                                Text(flyover ? "ON TRACK" : "FLYOVER").stamp()
                            }
                        }
                        Spacer(minLength: 0)
                        PrimaryButton(title: nextTitle, enabled: nextEnabled) {
                            haptics.tap()
                            if store.state.screen == "mode" { store.start() } else { store.next() }
                        }
                    }
                    if store.state.building {
                        BuildCard(text: store.state.buildText, progress: store.state.build)
                            .padding(.bottom, 2)
                            .transition(.opacity.combined(with: .offset(y: 16)))
                    }
                }
                .animation(Gr.spring, value: store.state.building)
                .animation(Gr.spring, value: step)
            }
        }
    }

    @ViewBuilder private var carButtons: some View {
        ForEach(store.catalog.cars.filter(\.available)) { car in
            Button { choose(car.id) } label: {
                Text(car.name.uppercased()).stamp(selected: car.id == store.state.car)
            }
            .frame(maxWidth: lineup ? .infinity : nil)
            .accessibilityLabel(car.name)
        }
    }

    private var nextEnabled: Bool {
        store.state.screen != "car" || (store.car?.available ?? true)
    }

    private var nextTitle: String {
        switch store.state.screen {
        case "track": return "Mode ↗"
        case "mode":
            switch store.state.mode {
            case "free": return "Start driving →"
            case "hotlap": return "Start hot lap →"
            case "topspeed": return "Start top speed →"
            default: return "Start race →"
            }
        default: return "Track ↗"
        }
    }

    private func finish(_ d: TrackDialog, _ result: String?) {
        dialog = nil
        guard let result else { return }
        switch d.kind {
        case .rename:
            store.renameTrack(d.trackID, to: result)
        case .delete:
            store.deleteTrack(d.trackID)
        }
    }
}

struct BackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("‹")
                .font(Gr.mono(20))
                .frame(width: 46, height: 46)
                .grGlass(opacity: 0.55)
                .contentShape(Circle())
        }
        .buttonStyle(GrPress(scale: 0.88))
        .accessibilityLabel("Back")
    }
}

struct PrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(Gr.display(17))
                .foregroundStyle(Gr.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 24)
                .frame(height: 46)
                .background(Rectangle().fill(enabled ? Gr.cream : Color(white: 0.5)))
                .shadow(color: .black.opacity(0.4), radius: 12, y: 8)
                .contentTransition(.interpolate)
                .animation(Gr.spring, value: title)
        }
        .buttonStyle(GrPress())
        .disabled(!enabled)
    }
}

struct BuildCard: View {
    let text: String
    let progress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(text.uppercased())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Text("\(Int((progress * 100).rounded()))%")
                    .foregroundStyle(Gr.amber)
                    .contentTransition(.numericText())
            }
            .font(Gr.mono(10))
            .tracking(0.8)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(Gr.amber)
                        .frame(width: max(6, g.size.width * min(max(progress, 0), 1)))
                }
            }
            .frame(height: 4)
        }
        .animation(.easeOut(duration: 0.4), value: progress)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 250)
        .grGlass(opacity: 0.7)
    }
}

struct LeftPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(8)
                .grGlass(opacity: 0.7)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(8)
            }
            .grGlass(opacity: 0.7)
        }
    }
}

struct CarStepPanel: View {
    let store: MenuStore
    let haptics: HapticsPlayer

    var body: some View {
        if let car = store.car {
            VStack(alignment: .leading, spacing: 5) {
                Text("ROADSTER RACING")
                    .font(Gr.display(17))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .grLegible()
                Text(car.name.uppercased())
                    .font(Gr.display(45))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .grLegible()
                Spacer(minLength: 4)
                Text(car.stats.map { $0.uppercased() }.joined(separator: "  /  "))
                    .font(Gr.title(14, heavy: false))
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)
                    .grLegible()
                if car.paints.indices.contains(store.state.paint) {
                    Text(car.paints[store.state.paint].name.uppercased())
                        .font(Gr.title(13, heavy: false)).grLegible()
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(car.paints.enumerated()), id: \.offset) { i, paint in
                            Button {
                                haptics.tap()
                                store.set("paint", i)
                            } label: {
                                PaintSphere(rgb: paint.rgb, selected: i == store.state.paint)
                                    .frame(width: 36, height: 38)
                            }
                            .accessibilityLabel(paint.name)
                        }
                    }
                }
                .frame(height: 40)
            }
            .animation(Gr.glide, value: car.id)
        }
    }
}

struct TrackStepPanel: View {
    let store: MenuStore
    let haptics: HapticsPlayer

    var body: some View {
        LeftPanel {
            if store.tracks.isEmpty {
                LeaderRow(title: store.state.track.isEmpty ? "WAITING FOR THE MAC" : store.state.track.uppercased(), value: "", on: false)
                    .frame(height: 32)
                    .padding(.horizontal, 12)
            }
            PillList(items: store.tracks, selected: store.state.track) { track in
                guard track.id != store.state.track else { return }
                haptics.tap()
                store.set("track", track.id)
            } row: { track, on in
                HStack(spacing: 8) {
                    TrackThumb(track: track, on: on)
                        .frame(width: 22, height: 16)
                    LeaderRow(title: track.name.uppercased(), value: track.length, on: on, size: 11)
                }
            }
            if store.canDraw {
                Button {
                    haptics.tap()
                    store.openDraw()
                } label: {
                    Text("+ DRAW A NEW TRACK")
                        .font(Gr.mono(11))
                        .tracking(1)
                        .foregroundStyle(Gr.amber)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Capsule().strokeBorder(Color(white: 0.4), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                        .contentShape(Capsule())
                }
                .buttonStyle(GrPress(scale: 0.95))
                .padding(.top, 6)
            }
        }
        .animation(Gr.spring, value: store.tracks.map(\.id))
    }
}

struct TrackThumb: View {
    let track: CatalogTrack
    let on: Bool

    var body: some View {
        let color = on ? Gr.ink : Color.white.opacity(0.75)
        if track.outline.count >= 3 {
            TrackOutlineShape(points: track.outline)
                .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        } else if track.modes.contains("topspeed") {
            VStack(spacing: 3) {
                Capsule().fill(color).frame(height: 2)
                Capsule().fill(color.opacity(0.6)).frame(width: 12, height: 2)
            }
            .frame(maxHeight: .infinity)
        } else {
            Capsule()
                .stroke(color, lineWidth: 1.6)
                .padding(.vertical, 2)
        }
    }
}

struct TrackOutlineShape: Shape {
    let points: [SIMD2<Double>]

    func path(in rect: CGRect) -> Path {
        let mapped = Self.fit(points, in: rect)
        var p = Path()
        guard let first = mapped.first else { return p }
        p.move(to: first)
        for q in mapped.dropFirst() { p.addLine(to: q) }
        p.closeSubpath()
        return p
    }

    static func transform(_ points: [SIMD2<Double>], in rect: CGRect) -> (scale: Double, offset: SIMD2<Double>) {
        guard let first = points.first else { return (1, .zero) }
        var lo = first
        var hi = first
        for q in points {
            lo = simd_min(lo, q)
            hi = simd_max(hi, q)
        }
        let size = hi - lo
        let scale = min(Double(rect.width) / max(size.x, 1e-6), Double(rect.height) / max(size.y, 1e-6))
        let mid = (lo + hi) / 2
        let center = SIMD2(Double(rect.midX), Double(rect.midY))
        return (scale, center - mid * scale)
    }

    static func fit(_ points: [SIMD2<Double>], in rect: CGRect) -> [CGPoint] {
        let t = transform(points, in: rect)
        return points.map { q in
            let v = q * t.scale + t.offset
            return CGPoint(x: v.x, y: v.y)
        }
    }
}

struct TrackMap: View {
    let outline: [SIMD2<Double>]
    let crossings: [TrackCrossing]
    var width: CGFloat = 7

    var body: some View {
        GeometryReader { g in
            let rect = CGRect(origin: .zero, size: g.size).insetBy(dx: width + 4, dy: width + 4)
            let t = TrackOutlineShape.transform(outline, in: rect)
            let shape = TrackOutlineShape(points: outline)
            ZStack {
                shape
                    .stroke(Color.black.opacity(0.45), style: StrokeStyle(lineWidth: width + 4, lineCap: .round, lineJoin: .round))
                    .padding(width + 4)
                shape
                    .stroke(Color.white, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                    .padding(width + 4)
                if outline.count >= 2 {
                    let a = outline[0] * t.scale + t.offset
                    let b = outline[1] * t.scale + t.offset
                    let d = simd_normalize(b - a)
                    let n = SIMD2(-d.y, d.x) * Double(width) * 0.9
                    Path { p in
                        p.move(to: CGPoint(x: a.x + n.x, y: a.y + n.y))
                        p.addLine(to: CGPoint(x: a.x - n.x, y: a.y - n.y))
                    }
                    .stroke(Gr.red, style: StrokeStyle(lineWidth: max(3, width * 0.7), lineCap: .butt))
                }
                ForEach(Array(crossings.enumerated()), id: \.offset) { _, c in
                    let v = SIMD2(c.x, c.y) * t.scale + t.offset
                    CrossingMark(tunnel: c.tunnel)
                        .position(x: v.x, y: v.y)
                }
            }
        }
    }
}

struct CrossingMark: View {
    let tunnel: Bool

    var body: some View {
        ZStack {
            Circle().fill(tunnel ? Gr.night : Gr.amber)
            Text(tunnel ? "T" : "B")
                .font(Gr.mono(8))
                .foregroundStyle(Gr.ink)
        }
        .frame(width: 14, height: 14)
        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
    }
}

struct TrackHero: View {
    @State private var details = false
    let store: MenuStore
    let haptics: HapticsPlayer
    let onDialog: (TrackDialog) -> Void

    var body: some View {
        if let track = store.track {
            VStack(alignment: .trailing, spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(track.drawn ? track.name : track.name.uppercased())
                        .font(track.drawn ? Gr.title(24) : Gr.display(24))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .grLegible()
                        .contentTransition(.opacity)
                    Text(track.detail.uppercased())
                        .font(Gr.mono(10))
                        .tracking(0.8)
                        .foregroundStyle(Color(white: 0.94))
                        .grLegible()
                }
                if track.drawn {
                    Button { details.toggle() } label: {
                        Text(details ? "CLOSE" : "DETAILS ↗").stamp(12)
                    }
                    if details {
                        DrawnCard(store: store, track: track, haptics: haptics, onDialog: onDialog)
                            .transition(.opacity)
                    }
                }
            }
            .onChange(of: track.id) { _, _ in details = false }
            .frame(maxWidth: 290, alignment: .trailing)
            .animation(Gr.spring, value: track.id)
        }
    }
}

struct DrawnCard: View {
    let store: MenuStore
    let track: CatalogTrack
    let haptics: HapticsPlayer
    let onDialog: (TrackDialog) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if track.outline.count >= 3 {
                TrackMap(outline: track.outline, crossings: track.crossings, width: 4)
                    .frame(height: 78)
            }
            ForEach(Array(store.state.facts.enumerated()), id: \.offset) { _, fact in
                if fact[0] != "AI" {
                    factRow(fact[0], fact[1], color: .white)
                }
            }
            factRow("AI", aiText, color: aiColor)
            HStack(spacing: 6) {
                smallButton("RENAME") {
                    onDialog(TrackDialog(kind: .rename, trackID: track.id, name: track.name))
                }
                smallButton("DELETE", tint: Gr.red) {
                    onDialog(TrackDialog(kind: .delete, trackID: track.id, name: track.name))
                }
            }
            .padding(.top, 2)
        }
        .padding(10)
        .frame(width: 280)
        .grGlass(opacity: 0.7)
    }

    private var aiText: String {
        if let f = store.state.facts.first(where: { $0.first == "AI" }) { return f[1].uppercased() }
        return "NOT TUNED YET"
    }

    private var aiColor: Color {
        switch store.state.aiState {
        case "tuned": return Gr.green
        case "tuning": return Gr.amber
        default: return Gr.dim
        }
    }

    private func factRow(_ key: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(key.uppercased()).foregroundStyle(Gr.dim).fixedSize()
            DottedLeader().offset(y: 3).frame(minWidth: 6)
            Text(value.uppercased())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .layoutPriority(1)
        }
        .font(Gr.mono(9.5))
    }

    private func smallButton(_ title: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button {
            haptics.tap()
            action()
        } label: {
            Text(title)
                .font(Gr.mono(10))
                .tracking(1)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(GrPress(scale: 0.92))
    }
}

struct ModeStepPanel: View {
    let store: MenuStore
    let haptics: HapticsPlayer

    struct Mode: Identifiable {
        let id: String
        let name: String
        let detail: String
    }

    static let all: [Mode] = [
        Mode(id: "race", name: "RACE", detail: "GRID + AI"),
        Mode(id: "free", name: "FREE DRIVE", detail: "TIMED LAPS"),
        Mode(id: "hotlap", name: "HOT LAP", detail: "LIVE DELTA"),
        Mode(id: "topspeed", name: "TOP SPEED", detail: "4-MILE RUNWAY"),
    ]

    var body: some View {
        let lot = store.modes.contains("topspeed")
        let modes = Self.all.filter { store.modes.contains($0.id) }.map { m in
            m.id == "free" && lot ? Mode(id: m.id, name: m.name, detail: "RAMPS + JUMPS") : m
        }
        LeftPanel {
            PillList(items: modes, selected: store.state.mode) { mode in
                guard mode.id != store.state.mode else { return }
                haptics.tap()
                store.set("mode", mode.id)
            } row: { mode, on in
                LeaderRow(title: mode.name, value: mode.detail, on: on)
            }
            Rectangle().fill(Gr.hairline).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 5)
            if store.state.mode == "race" {
                GrStepper(title: "AI level", value: levelName, canDown: level > 1, canUp: level < store.catalog.aiLevels.count, height: 32) { d in
                    haptics.tap()
                    store.set("ai_level", Double(min(max(level + d, 1), store.catalog.aiLevels.count)))
                }
                GrStepper(title: "Opponents", value: "\(store.state.opponents)", canDown: store.state.opponents > 0, canUp: store.state.opponents < 11, height: 32) { d in
                    haptics.tap()
                    store.set("opponents", min(max(store.state.opponents + d, 0), 11))
                }
                GrStepper(title: "Laps", value: "\(store.state.laps)", canDown: store.state.laps > 1, canUp: store.state.laps < 20, height: 32) { d in
                    haptics.tap()
                    store.set("laps", min(max(store.state.laps + d, 1), 20))
                }
            }
            let graphics = store.catalog.graphics
            GrStepper(title: "Graphics", value: graphics.indices.contains(store.state.graphics) ? graphics[store.state.graphics] : "—", canDown: store.state.graphics > 0, canUp: store.state.graphics < graphics.count - 1, height: 32) { d in
                haptics.tap()
                store.set("graphics", min(max(store.state.graphics + d, 0), graphics.count - 1))
            }
        }
        .animation(Gr.spring, value: store.state.mode)
    }

    private var level: Int { Int(store.state.aiLevel.rounded()) }

    private var levelName: String {
        let names = store.catalog.aiLevels
        return names[min(max(level - 1, 0), names.count - 1)]
    }
}

struct ModeHero: View {
    let store: MenuStore

    var body: some View {
        let s = store.state
        let race = s.mode == "race"
        let field = race ? s.opponents + 1 : 1
        let levels = store.catalog.aiLevels
        let level = levels[min(max(Int(s.aiLevel.rounded()) - 1, 0), levels.count - 1)]
        VStack(alignment: .trailing, spacing: 4) {
            Text(race ? "ON THE GRID" : (ModeStepPanel.all.first { $0.id == s.mode }?.name ?? ""))
                .font(Gr.mono(10))
                .tracking(1.4)
                .foregroundStyle(Color(white: 0.85))
                .grLegible()
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text("\(field)")
                    .font(Gr.display(45))
                    .grLegible()
                    .contentTransition(.numericText(value: Double(field)))
                Text(race ? "CARS · \(s.laps) LAPS" : "CAR · \(subtitle(s.mode, lot: store.modes.contains("topspeed")))")
                    .font(Gr.title(13, heavy: false)).grLegible()
                    .foregroundStyle(Gr.cream)
                    .contentTransition(.numericText())
            }
            if race {
                Text("You start P\(field) · \(level) AI")
                    .font(Gr.title(12, heavy: false))
                    .foregroundStyle(Color(white: 0.9))
                    .grLegible()
            }
        }
        .animation(Gr.spring, value: field)
        .animation(Gr.spring, value: s.laps)
        .animation(Gr.spring, value: s.mode)
    }

    private func subtitle(_ mode: String, lot: Bool) -> String {
        switch mode {
        case "free" where lot: return "RAMPS + JUMPS"
        case "hotlap": return "LIVE DELTA"
        case "topspeed": return "4-MILE RUNWAY"
        default: return "TIMED LAPS"
        }
    }
}

struct TrackDialog: Identifiable, Equatable {
    enum Kind { case rename, delete }
    let kind: Kind
    let trackID: String
    let name: String
    var id: String { "\(kind)-\(trackID)" }
}

struct TrackDialogView: View {
    let dialog: TrackDialog
    let haptics: HapticsPlayer
    let onFinish: (String?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { onFinish(nil) }
            VStack(alignment: .leading, spacing: 12) {
                Text(dialog.kind == .rename ? "Rename track" : "Delete \(dialog.name)?")
                    .font(dialog.kind == .rename ? Gr.display(18) : Gr.title(18))
                if dialog.kind == .rename {
                    TextField("Track name", text: $text)
                        .font(Gr.mono(14))
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit { onFinish(text) }
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                } else {
                    Text("Its drawing and best laps go with it. This can't be undone.")
                        .font(Gr.title(13, heavy: false))
                        .foregroundStyle(Color(white: 0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button {
                        haptics.tap()
                        onFinish(nil)
                    } label: {
                        Text("CANCEL")
                            .font(Gr.display(14))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(GrPress())
                    Button {
                        haptics.tap()
                        onFinish(dialog.kind == .rename ? text : dialog.trackID)
                    } label: {
                        Text(dialog.kind == .rename ? "RENAME" : "DELETE")
                            .font(Gr.display(14))
                            .foregroundStyle(dialog.kind == .rename ? Gr.ink : .white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(Capsule().fill(dialog.kind == .rename ? Color.white : Gr.red))
                    }
                    .buttonStyle(GrPress())
                    .disabled(dialog.kind == .rename && text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .foregroundStyle(.white)
            .padding(18)
            .frame(width: 340)
            .grGlass(opacity: 0.82)
            .padding(.top, dialog.kind == .rename ? 24 : 90)
        }
        .onAppear {
            text = dialog.name
            if dialog.kind == .rename { focused = true }
        }
    }
}
