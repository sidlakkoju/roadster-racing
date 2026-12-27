import SwiftUI

struct TuningView: View {
    let store: TuningStore
    let menu: MenuStore
    @State private var whole = true
    @State private var replay = 0
    var onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var category = ""
    @State private var selected: Int?
    @State private var query = ""
    @State private var searchOpen = false
    @State private var changedOnly = false
    @State private var confirmingReset = false
    @State private var dragging = false
    @FocusState private var searchFocused: Bool
    @Namespace private var pills

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing, 16)
            VStack(spacing: 10) {
                topBar
                if store.rows.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                        Text(store.status.isEmpty ? "WAITING FOR THE MAC…" : store.status)
                            .font(Gr.mono(11))
                            .tracking(1)
                            .foregroundStyle(Gr.dim)
                        Button {
                            store.refresh()
                        } label: {
                            Text("RETRY")
                                .font(Gr.mono(11))
                                .tracking(1)
                                .padding(.horizontal, 16)
                                .frame(height: 30)
                                .background(Capsule().fill(Gr.chip))
                        }
                        .buttonStyle(GrPress())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        rail.frame(width: min(150, geo.size.width * 0.18))
                        rowList.frame(width: min(225, geo.size.width * 0.26))
                        VStack(spacing: 5) {
                            MenuSceneView(backdrop: menu.venue(inspecting: true, liveCar: previewCar), focusShift: 0,
                                          fallbackCar: previewCar?.model,
                                          detail: whole ? "" : selectedRow?.name ?? "",
                                          preview: selectedRow.map { TuningPreview($0, replay: replay) },
                                          hinges: previewCar?.hinges ?? [], onPick: pick)
                                .overlay(alignment: .topLeading) {
                                    if let row = selectedRow, canReplay(row) {
                                        Button { replay += 1 } label: { Text("REPLAY").stamp(11) }.padding(5)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    Button { whole.toggle() } label: {
                                        Text(whole ? "FOCUS" : "WHOLE CAR").stamp(11)
                                    }.padding(5)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                            editor
                        }
                    }
                }
            }
            .padding(.leading, side)
            .padding(.trailing, side)
            .padding(.top, max(geo.safeAreaInsets.top, 10))
            .padding(.bottom, max(geo.safeAreaInsets.bottom, 10))
            .ignoresSafeArea()
        }
        .foregroundStyle(.white)
        .background {
            RadialGradient(colors: [Color(white: 0.13), Gr.ground], center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0, endRadius: 520)
                .ignoresSafeArea()
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("Reset everything?", isPresented: $confirmingReset) {
            Button("Reset all", role: .destructive) { store.resetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every setting in every section goes back to its default. Nothing is written to disk until you save.")
        }
        .onChange(of: menu.state.car, initial: true) { _, _ in
            store.begin(car: menu.visible ? menu.car : nil)
            whole = true
        }
        .onDisappear { store.close() }
        .onChange(of: store.categories) { _, cats in
            if !cats.contains(category) { category = cats.first ?? "" }
        }
        .animation(Gr.spring, value: current)
        .animation(Gr.spring, value: selectedRow?.id)
        .animation(Gr.spring, value: changedOnly)
        .animation(Gr.spring, value: searchOpen)
    }

    private var previewCar: CatalogCar? {
        menu.catalog.cars.first { $0.name == store.carName } ?? menu.car
    }

    private func canReplay(_ row: TuningRow) -> Bool {
        let group = TuningPreview(row, replay: replay).group
        if group == "fans" { return previewCar?.id == "roadster" }
        return !group.isEmpty && previewCar?.hinges.contains { $0.group == group || $0.group == "aero" } == true
    }

    private func pick(_ field: String) {
        guard let row = store.rows.first(where: { $0.name == field }) else { return }
        query = ""
        searchOpen = false
        changedOnly = false
        category = row.category
        selected = row.id
        whole = false
    }

    private var current: String {
        store.categories.contains(category) ? category : (store.categories.first ?? "")
    }

    private var visibleRows: [TuningRow] {
        let source = query.isEmpty ? store.rows(in: current) : store.rows.filter { $0.matches(query) }
        return changedOnly ? source.filter(\.changed) : source
    }

    private var selectedRow: TuningRow? {
        let rows = visibleRows
        if let selected, let row = rows.first(where: { $0.id == selected }) { return row }
        return rows.first
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                if let onDone { onDone() } else { dismiss() }
            } label: {
                Text("DONE")
                    .font(Gr.mono(12))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .grGlass(opacity: 0.55)
            }
            .buttonStyle(GrPress())
            if searchOpen {
                searchField
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("TUNING")
                        .font(Gr.display(14))
                    if !store.carName.isEmpty {
                        Text(store.carName.uppercased())
                            .font(Gr.mono(10))
                            .tracking(0.8)
                            .foregroundStyle(Gr.dim)
                            .lineLimit(1)
                    }
                    if store.changedCount > 0 || store.unsaved {
                        Text(statusLine)
                            .font(Gr.mono(10))
                            .tracking(1)
                            .foregroundStyle(Gr.amber)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                Button {
                    searchOpen = true
                    searchFocused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 30, height: 30)
                        .grGlass(opacity: 0.55)
                }
                .buttonStyle(GrPress(scale: 0.88))
                .accessibilityLabel("Search")
            }
            Button {
                changedOnly.toggle()
            } label: {
                Text("CHANGED ONLY · \(store.changedCount)")
                    .font(Gr.mono(11))
                    .tracking(0.6)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .foregroundStyle(changedOnly ? Gr.ink : (store.changedCount > 0 ? Gr.amber : Gr.dim))
                    .background {
                        if changedOnly {
                            Capsule().fill(Gr.amber)
                        } else {
                            Capsule().fill(Color(white: 0.055).opacity(0.6))
                        }
                    }
            }
            .buttonStyle(GrPress())
            .accessibilityLabel("Changed only, \(store.changedCount)")
            .accessibilityAddTraits(changedOnly ? .isSelected : [])
            Menu {
                Button("Start race") { store.go(to: "race") }
                Button("Go to track") { store.go(to: "track") }
            } label: {
                Image(systemName: "location.fill")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30)
                    .grGlass(opacity: 0.55)
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Teleport")
            Button {
                store.save()
            } label: {
                Text("SAVE")
                    .font(Gr.mono(12))
                    .foregroundStyle(Gr.ink)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(GrPress())
            .disabled(store.rows.isEmpty)
        }
        .frame(height: 34)
    }

    private var statusLine: String {
        var parts: [String] = []
        if store.changedCount > 0 { parts.append("\(store.changedCount) CHANGED") }
        if store.unsaved { parts.append("NOT SAVED") }
        return parts.joined(separator: " · ")
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Gr.dim)
            TextField("Search settings", text: $query)
                .font(Gr.mono(12, bold: false))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
            Button {
                query = ""
                searchOpen = false
                searchFocused = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Gr.dim)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close search")
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .grGlass(opacity: 0.55)
    }

    private var rail: some View {
        VStack(spacing: 4) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.categories, id: \.self) { name in
                        let on = query.isEmpty && name == current
                        let n = store.changedCount(in: name)
                        Button {
                            whole = false
                            category = name
                            selected = nil
                            query = ""
                            searchOpen = false
                            searchFocused = false
                        } label: {
                            HStack(spacing: 6) {
                                Text(name.uppercased())
                                    .font(Gr.title(12, heavy: on))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer(minLength: 4)
                                if n > 0 {
                                    Text("\(n)")
                                        .font(Gr.mono(11))
                                        .foregroundStyle(on ? Gr.ink : Gr.amber)
                                        .contentTransition(.numericText())
                                }
                            }
                            .foregroundStyle(on ? Gr.ink : Color(white: 0.82))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background {
                                if on {
                                    Capsule().fill(Color.white)
                                        .matchedGeometryEffect(id: "category", in: pills)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(GrPress(scale: 0.96))
                        .accessibilityLabel(n > 0 ? "\(name), \(n) changed" : name)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            Button {
                searchFocused = false
                confirmingReset = true
            } label: {
                Text("RESET ALL…")
                    .font(Gr.mono(10))
                    .tracking(0.6)
                    .foregroundStyle(Gr.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
            }
            .buttonStyle(GrPress())
        }
        .padding(6)
        .grGlass(opacity: 0.7)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var rowList: some View {
        let rows = visibleRows
        return VStack(spacing: 0) {
            if rows.isEmpty {
                VStack(spacing: 6) {
                    Text(emptyTitle.uppercased())
                        .font(Gr.mono(11))
                        .multilineTextAlignment(.center)
                    Text(changedOnly ? "Turn off “Changed only” to see every setting." : "Try another word.")
                        .font(Gr.title(11, heavy: false))
                        .foregroundStyle(Gr.dim)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(sections(rows), id: \.title) { section in
                                if !section.title.isEmpty {
                                    Text(section.title.uppercased())
                                        .font(Gr.mono(9))
                                        .tracking(1.2)
                                        .foregroundStyle(Gr.dim)
                                        .lineLimit(1)
                                        .padding(.top, 6)
                                        .padding(.bottom, 2)
                                        .padding(.leading, 10)
                                }
                                ForEach(section.rows) { row in
                                    rowButton(row)
                                        .id(row.id)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.immediately)
                    .id(query.isEmpty ? current : "search")
                    .onChange(of: selectedRow?.id) { _, id in
                        if let id { withAnimation(Gr.glide) { proxy.scrollTo(id) } }
                    }
                }
            }
        }
        .grGlass(opacity: 0.7)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func rowButton(_ row: TuningRow) -> some View {
        let on = row.id == selectedRow?.id
        return Button {
            searchFocused = false
            whole = false
            selected = row.id
        } label: {
            HStack(spacing: 0) {
                Circle()
                    .fill(row.changed ? Gr.amber : .clear)
                    .frame(width: 6, height: 6)
                    .padding(.trailing, 7)
                Text(row.label.uppercased())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
                DottedLeader(color: on ? Gr.dim : Gr.leader)
                    .offset(y: 4)
                    .frame(minWidth: 6)
                    .padding(.horizontal, 6)
                Text(valueText(row))
                    .lineLimit(1)
                    .layoutPriority(2)
                    .contentTransition(.numericText())
            }
            .font(Gr.title(12, heavy: on))
            .foregroundStyle(on ? Gr.ink : Color(white: 0.88))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                if on {
                    Capsule().fill(Color.white)
                        .matchedGeometryEffect(id: "row", in: pills)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(GrPress(scale: 0.97))
        .accessibilityLabel("\(row.label), \(row.formatted) \(row.unit)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func valueText(_ row: TuningRow) -> String {
        row.isToggle ? row.formatted.uppercased() : row.formatted
    }

    @ViewBuilder
    private var editor: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(query.isEmpty ? "\(current.uppercased()) · \(store.rows(in: current).count)" : "RESULTS · \(visibleRows.count)")
                    .font(Gr.mono(10))
                    .tracking(1.2)
                    .foregroundStyle(Gr.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if query.isEmpty {
                    let n = store.changedCount(in: current)
                    Button {
                        store.resetSection(current)
                    } label: {
                        Text("RESET SECTION")
                            .font(Gr.mono(10))
                            .tracking(0.8)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(Color.white.opacity(n > 0 ? 0.12 : 0.04)))
                            .foregroundStyle(n > 0 ? .white : Gr.faint)
                    }
                    .buttonStyle(GrPress())
                    .disabled(n == 0)
                }
            }
            if let row = selectedRow {
                EditorCard(row: row, store: store, dragging: $dragging)
                    .id(row.id)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
            if !store.status.isEmpty {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.status.hasPrefix("Save failed") ? Gr.red : Gr.green)
                        .frame(width: 7, height: 7)
                    Text(store.status.uppercased())
                        .font(Gr.mono(10))
                        .tracking(0.6)
                        .foregroundStyle(store.status.hasPrefix("Save failed") ? Gr.red : Gr.green)
                        .lineLimit(2)
                }
                .transition(.opacity)
            }
        }
        .animation(Gr.spring, value: store.status)
    }

    private var emptyTitle: String {
        if !query.isEmpty { return "Nothing matches “\(query)”" }
        return changedOnly ? "Nothing changed in \(current)" : "No settings"
    }

    private func sections(_ rows: [TuningRow]) -> [(title: String, rows: [TuningRow])] {
        var result: [(title: String, rows: [TuningRow])] = []
        let searching = !query.isEmpty
        let multi = searching || store.groups(in: current).count > 1
        for row in rows {
            let title = multi ? (searching ? "\(row.category) · \(row.group)" : row.group) : ""
            if let last = result.indices.last, result[last].title == title {
                result[last].rows.append(row)
            } else {
                result.append((title, [row]))
            }
        }
        return result
    }
}

struct EditorCard: View {
    let row: TuningRow
    let store: TuningStore
    @Binding var dragging: Bool

    private var span: Double { max(row.max - row.min, 1e-9) }

    private func fraction(_ v: Double) -> CGFloat {
        CGFloat(min(max((v - row.min) / span, 0), 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label)
                        .font(Gr.display(14))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if !row.help.isEmpty {
                        Text(row.help)
                            .font(Gr.title(11, heavy: false))
                            .foregroundStyle(Color(white: 0.72))
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(row.isToggle ? row.formatted.uppercased() : row.formatted)
                        .font(Gr.display(28))
                        .foregroundStyle(row.changed ? Color(red: 1, green: 0.81, blue: 0.36) : .white)
                        .grLegible()
                        .contentTransition(.numericText(value: row.value))
                        .rotation3DEffect(.degrees(row.isToggle ? 0 : (Double(fraction(row.value)) - 0.5) * 35), axis: (x: 0, y: 1, z: 0), anchor: UnitPoint(x: 0.5, y: 0.8), perspective: 0.6)
                        .scaleEffect(dragging ? 1.05 : 1, anchor: .bottom)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if !row.unit.isEmpty {
                        Text(row.unit)
                            .font(Gr.mono(10))
                            .foregroundStyle(Gr.dim)
                    }
                }
                .animation(Gr.spring, value: row.value)
                .animation(Gr.snap, value: dragging)
            }
            if row.isToggle {
                GrSegmented(options: ["Off", "On"], selected: row.value > 0.5 ? 1 : 0, fill: { $0 == 1 ? Gr.green : .white }) { i in
                    store.set(row.id, Double(i), final: true)
                }
                .frame(maxWidth: 220)
            } else {
                HStack(spacing: 8) {
                    step("‹", -1, enabled: row.value > row.min + row.step * 0.01)
                    track
                    step("›", 1, enabled: row.value < row.max - row.step * 0.01)
                }
            }
            HStack(spacing: 8) {
                Text("DEFAULT \(row.defaultText) \(row.unit)")
                    .font(Gr.mono(9))
                    .tracking(0.6)
                    .foregroundStyle(Gr.faint)
                Spacer(minLength: 0)
                if row.changed {
                    Button {
                        store.reset(row.id)
                    } label: {
                        Text("↺ \(row.defaultText)")
                            .font(Gr.mono(11))
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .overlay(Capsule().strokeBorder(Gr.amber, lineWidth: 1.5))
                            .foregroundStyle(Gr.amber)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(GrPress())
                    .accessibilityLabel("Reset \(row.label) to \(row.defaultText)")
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .frame(height: 26)
            .animation(Gr.spring, value: row.changed)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .grGlass(opacity: 0.72)
    }

    private func step(_ glyph: String, _ direction: Double, enabled: Bool) -> some View {
        Button {
            store.nudge(row.id, by: direction)
        } label: {
            Text(glyph)
                .font(Gr.mono(15))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(enabled ? 0.12 : 0.04)))
                .foregroundStyle(enabled ? .white : Gr.faint)
                .contentShape(Circle())
        }
        .buttonStyle(GrPress(scale: 0.86))
        .disabled(!enabled)
        .accessibilityLabel("\(direction < 0 ? "Decrease" : "Increase") \(row.label)")
    }

    private func value(at x: CGFloat, width: CGFloat) -> Double {
        let t = Double(min(max(x / max(width, 1), 0), 1))
        let raw = row.min + t * span
        let snapped = row.min + ((raw - row.min) / row.step).rounded() * row.step
        return min(max(snapped, row.min), row.max)
    }

    private var track: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let zero = row.min < 0 && row.max > 0 ? fraction(0) : 0
            let t = fraction(row.value)
            ZStack(alignment: .leading) {
                Canvas { ctx, size in
                    var dots = Path()
                    var x: CGFloat = 3
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x - 1.5, y: size.height / 2 - 1.5, width: 3, height: 3))
                        x += 12
                    }
                    ctx.fill(dots, with: .color(.white.opacity(0.35)))
                }
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(abs(t - zero) * w, 0), height: 4)
                    .offset(x: min(t, zero) * w)
                Rectangle()
                    .fill(Gr.amber)
                    .frame(width: 2, height: 22)
                    .offset(x: fraction(row.defaultValue) * w - 1)
                Circle()
                    .fill(Color.white)
                    .frame(width: 28, height: 28)
                    .shadow(color: .black.opacity(0.6), radius: 5, y: 3)
                    .scaleEffect(dragging ? 1.25 : 1)
                    .offset(x: t * w - 14)
            }
            .frame(width: w, height: geo.size.height)
            .animation(dragging ? nil : Gr.spring, value: row.value)
            .animation(Gr.snap, value: dragging)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging { dragging = true }
                        store.editing = row.id
                        store.set(row.id, value(at: g.location.x, width: w), final: false)
                    }
                    .onEnded { g in
                        store.set(row.id, value(at: g.location.x, width: w), final: true)
                        store.editing = nil
                        dragging = false
                    }
            )
        }
        .frame(height: 34)
        .padding(.horizontal, 14)
        .accessibilityElement()
        .accessibilityLabel(row.label)
        .accessibilityValue("\(row.formatted) \(row.unit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: store.nudge(row.id, by: 1)
            case .decrement: store.nudge(row.id, by: -1)
            @unknown default: break
            }
        }
    }
}
