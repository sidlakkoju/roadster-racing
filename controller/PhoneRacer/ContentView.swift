import Combine
import SwiftUI

struct ContentView: View {
    let link: ControllerLink
    let tuning: TuningStore
    let haptics: HapticsPlayer
    let menu: MenuStore
    @State private var tuningOpen = false
    @State private var showingSettings = false
    @AppStorage("macHosts") private var savedHosts = ""
    @AppStorage("diagnostics") private var diagnostics = false
    @State private var game = GameState()
    @State private var lookingBack = false
    private let stateTimer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    @AppStorage("macPort") private var savedPort = Int(ControllerLink.defaultPort)
    @AppStorage("hostId") private var savedHostId = ""
    @AppStorage("hostKey") private var savedHostKey = ""
    @AppStorage("webRoom") private var savedRoom = ""
    @AppStorage("webSignal") private var savedSignal = ""
    @State private var scanning = false
    @State private var welcoming = false
    @State private var enteringHost = false
    @State private var connectionOpen = false
    @State private var manualHost = ""
    @State private var boosting = false
    @State private var flying = false
    @AppStorage("flightControls") private var flightControls: FlightControls = .absolute
    private var stickMode: Bool { flightControls != .imu }
    @GestureState private var stickInput = SIMD2<Float>.zero
    @State private var rewind = RewindHold()
    @State private var look = LookUI()
    @State private var lookResets = 0
    @State private var moreOpen = false
    @State private var resetSpin = 0.0
    @AppStorage("gripLeft") private var gripLeft = PadLayout.defaultGrip
    @AppStorage("gripRight") private var gripRight = PadLayout.defaultGrip
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if game.navigation == "draw" {
                DrawView(store: menu, sketch: menu.sketch, haptics: haptics, panelWidth: 0, compact: true)
                    .padding(10)
                    .onDisappear { menu.sketch.begin(name: "") }
            } else if let panel = rewind.panel(navigation: game.navigation, rewinding: game.rewinding), !panel.isEmpty, !game.garage {
                NavigationPad(panel: panel, store: menu, roadster: game.rocket >= 0, link: link, haptics: haptics, onSettings: { showingSettings = true },
                              onRewind: setRewinding)
            } else if game.navigation == nil && menu.visible {
                MenuView(store: menu, tuning: tuning, haptics: haptics) { showingSettings = true }
                    .transition(.opacity)
            } else {
                controller
                    .transition(.opacity)
            }
        }
        .accessibilityHidden(welcoming)
        .overlay {
            if connectionOpen {
                ConnectionCard(link: link, canReconnect: savedPayload != nil, haptics: haptics,
                               onReconnect: { if let saved = savedPayload { link.pair(saved) } },
                               onPair: {
                                   connectionOpen = false
                                   scanning = true
                               },
                               onClose: { connectionOpen = false })
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .overlay {
            if welcoming {
                WelcomeView(haptics: haptics, onScan: { scanning = true }, onSkip: { welcoming = false })
                    .transition(.opacity)
            }
        }
        .animation(Gr.spring, value: connectionOpen)
        .animation(.easeInOut(duration: 0.25), value: welcoming)
        .animation(.easeInOut(duration: 0.25), value: menu.visible)
        .background(Gr.ground)
        .onReceive(stateTimer) { _ in
            var next = link.gameState()
            if !next.paused {
                next.history = nil
            }
            if next != game {
                game = next
            }
            menu.observe(gameMenu: next.menu)
        }
        .onChange(of: menu.visible) { _, visible in
            if visible { releaseInputs() }
        }
        .onChange(of: game.navigation) { _, panel in
            if let panel, !panel.isEmpty { releaseInputs() }
        }
        .onChange(of: game.paused) { _, paused in
            if paused { moreOpen = false }
        }
        .onChange(of: game.garage) { _, inGarage in
            if inGarage {
                releaseInputs()
                showingSettings = true
            }
        }
        .onAppear {
            link.start()
            if let saved = savedPayload {
                link.pair(saved)
            } else {
                welcoming = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { releaseInputs() }
        }
        .onOpenURL { url in
            if let payload = PairingPayload(string: url.absoluteString) {
                apply(payload)
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            PairingScannerSheet(
                onPaired: { payload in
                    apply(payload)
                    scanning = false
                },
                onCancel: { scanning = false }
            )
        }
        .fullScreenCover(isPresented: $tuningOpen) {
            TuningView(store: tuning, menu: menu)
        }
        .sheet(isPresented: $showingSettings, onDismiss: { if game.garage { tuning.leaveGarage() } }) {
            SettingsSheet(
                tuning: tuning,
                menu: menu,
                menuAvailable: game.menu != nil && !menu.visible,
                flightControls: $flightControls,
                onConnection: {
                    showingSettings = false
                    openConnection()
                },
                onPair: {
                    showingSettings = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { scanning = true }
                },
                onMainMenu: { menu.open() }
            )
        }
        .alert("Computer IP address", isPresented: $enteringHost) {
            TextField("192.168.1.20", text: $manualHost)
                .keyboardType(.numbersAndPunctuation) // decimalPad has a comma for the dot in many regions
            Button("Connect") {
                let host = manualHost.trimmingCharacters(in: .whitespaces)
                if !host.isEmpty {
                    apply(PairingPayload(hosts: [host], port: ControllerLink.defaultPort))
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private struct Layout {
        let size: CGSize
        let side: CGFloat
        let column: CGFloat
        let gap: CGFloat
        let top: CGFloat
        let pad: CGFloat
        let bottom: CGFloat

        init(_ size: CGSize) {
            self.size = size
            side = max(16, min(48, size.width * 0.047))
            column = size.width * 0.194
            gap = 14
            top = 14
            pad = 70
            bottom = 14
        }

        var lookBack: CGRect { CGRect(x: side, y: top, width: column, height: pad) }
        var lookAround: CGRect { CGRect(x: size.width - side - column, y: top, width: column, height: pad) }
        var stripTop: CGFloat { top + pad + 12 }
        var center: CGRect {
            let x = side + column + gap
            return CGRect(x: x, y: top, width: size.width - 2 * x, height: size.height - top - bottom)
        }
        var lockTarget: CGRect {
            let s: CGFloat = 58
            return CGRect(x: lookAround.midX - s / 2, y: lookAround.maxY + 50, width: s, height: s)
        }
        var brakeFrame: CGRect { CGRect(x: 0, y: 0, width: side + column + gap / 2, height: size.height) }
        var throttleFrame: CGRect { CGRect(x: size.width - side - column - gap / 2, y: 0, width: side + column + gap / 2, height: size.height) }
        var brakeVisual: UIEdgeInsets { UIEdgeInsets(top: stripTop, left: side, bottom: bottom, right: gap / 2) }
        var throttleVisual: UIEdgeInsets { UIEdgeInsets(top: stripTop, left: gap / 2, bottom: bottom, right: side) }
    }

    private var showJets: Bool {
        game.rocket >= 0 && !game.paused && !game.rewinding && !moreOpen
    }

    private var showStick: Bool {
        showJets && game.supportsStick && stickMode && game.pilot != 0
    }

    private func stickFrame(in center: CGRect) -> CGRect {
        // The camera and status rows use the first 218 points.
        let size = max(1, min(144, center.height - 226, (center.width - 10) / 2))
        return CGRect(x: center.maxX - size, y: center.maxY - size, width: size, height: size)
    }

    private var controller: some View {
        GeometryReader { geo in
            if PadLayout.fits(geo.size) {
                padController(PadLayout(size: geo.size, left: gripLeft, right: gripRight))
            } else {
                phoneController(geo.size)
            }
        }
        .ignoresSafeArea()
        .onChange(of: flightControls == .absolute, initial: true) { _, absolute in
            link.setAbsoluteRoll(absolute)
        }
        .onChange(of: stickMode ? (showStick ? stickInput : .zero) : nil, initial: true) { _, input in
            link.setFlightStick(input)
        }
    }

    private func backdrop(_ width: CGFloat) -> some View {
        RadialGradient(colors: [Color(white: 0.114), Gr.ground], center: UnitPoint(x: 0.5, y: 0.3), startRadius: 0, endRadius: width * 0.55)
    }

    @ViewBuilder private func phoneController(_ size: CGSize) -> some View {
        let l = Layout(size)
        let center = l.center
        let lookArea = CGRect(x: center.minX, y: center.minY + 116, width: center.width, height: center.height - 116)
        ZStack(alignment: .topLeading) {
            backdrop(size.width)
            PedalStrip(kind: .brake, visual: l.brakeVisual) { link.setBrake($0) }
                .frame(width: l.brakeFrame.width, height: l.brakeFrame.height)
            PedalStrip(kind: .throttle, visual: l.throttleVisual) { link.setThrottle($0) }
                .frame(width: l.throttleFrame.width, height: l.throttleFrame.height)
                .offset(x: l.throttleFrame.minX)
            centerColumn(stickInset: showStick ? stickFrame(in: center).width + 10 : 0)
                .frame(width: center.width, height: center.height, alignment: .top)
                .offset(x: center.minX, y: center.minY)
            lookLock(pad: l.lookAround, target: l.lockTarget, area: lookArea)
                .allowsHitTesting(false)
            lookBackButton
                .frame(width: l.lookBack.width, height: l.lookBack.height)
                .offset(x: l.lookBack.minX, y: l.lookBack.minY)
            lookPad()
                .frame(width: l.lookAround.width, height: l.lookAround.height)
                .offset(x: l.lookAround.minX, y: l.lookAround.minY)
                .allowsHitTesting(false)
            if showJets {
                rocketControls(in: center)
            }
            if showStick {
                flightStick(in: stickFrame(in: center))
            }
            OrbitSurface(pad: l.lookAround, lockTarget: l.lockTarget, viewArea: lookArea,
                         stickArea: showStick ? stickFrame(in: center) : .null, resets: lookResets) { setOrbit($0) }
        }
        .foregroundStyle(.white)
    }

    /// Everything used while driving sits in one cluster per thumb, at the sides of the iPad.
    private func padController(_ l: PadLayout) -> some View {
        let strip = PadLayout.side + PadLayout.column + PadLayout.gap / 2
        return ZStack(alignment: .topLeading) {
            backdrop(l.size.width)
            PedalStrip(kind: .brake, visual: padInsets(l.brake, in: l, x: 0), onChange: { link.setBrake($0) }, onGrip: { y in
                gripLeft = l.grip(at: y)
                let next = PadLayout(size: l.size, left: gripLeft, right: gripRight)
                return padInsets(next.brake, in: next, x: 0)
            })
                .frame(width: strip, height: l.size.height)
            PedalStrip(kind: .throttle, visual: padInsets(l.throttle, in: l, x: l.size.width - strip), onChange: { link.setThrottle($0) }, onGrip: { y in
                gripRight = l.grip(at: y)
                let next = PadLayout(size: l.size, left: gripLeft, right: gripRight)
                return padInsets(next.throttle, in: next, x: l.size.width - strip)
            })
                .frame(width: strip, height: l.size.height)
                .offset(x: l.size.width - strip)
            padCenter
                .placed(l.center)
            lookLock(pad: l.lookAround, target: l.lockTarget, area: l.center)
                .allowsHitTesting(false)
            lookBackButton.placed(l.lookBack)
            lookPad(hintLines: 2).placed(l.lookAround)
                .allowsHitTesting(false)
            pauseTile.placed(l.pause)
            rewindTile.placed(l.rewind)
            viewButton.placed(l.view)
                .opacity(game.paused ? 0.35 : 1)
                .allowsHitTesting(!game.paused)
            if showJets {
                jets(stacked: true, width: l.jets.width, height: l.jets.height)
                    .placed(l.jets)
            }
            if showStick {
                flightStick(in: l.stick)
            }
            OrbitSurface(pad: l.lookAround, lockTarget: l.lockTarget, viewArea: l.center,
                         stickArea: showStick ? l.stick : .null, resets: lookResets) { setOrbit($0) }
        }
        .foregroundStyle(.white)
    }

    private func padInsets(_ pedal: CGRect, in l: PadLayout, x: CGFloat) -> UIEdgeInsets {
        let width = PadLayout.side + PadLayout.column + PadLayout.gap / 2
        return UIEdgeInsets(top: pedal.minY, left: pedal.minX - x, bottom: l.size.height - pedal.maxY, right: x + width - pedal.maxX)
    }

    private var padCenter: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 24) {
                TimelineView(.animation) { _ in
                    TiltGauge(angle: link.currentSteer(), scale: 1.7)
                }
                .frame(maxWidth: 340)
                statusRow
                VStack(spacing: 12) {
                    resetViewButton
                    if diagnostics {
                        diagnosticsGrid
                            .transition(.opacity)
                    }
                }
                .opacity(game.paused ? 0 : 1)
                .allowsHitTesting(!game.paused)
            }
            moreTray
                .frame(maxHeight: .infinity, alignment: .bottom)
                .offset(y: moreOpen && !game.paused ? 0 : 60)
                .opacity(moreOpen && !game.paused ? 1 : 0)
                .allowsHitTesting(moreOpen && !game.paused)
            pauseCard
                .frame(height: 280)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .scaleEffect(game.paused ? 1 : 0.96)
                .opacity(game.paused ? 1 : 0)
                .allowsHitTesting(game.paused)
        }
        .animation(Gr.spring, value: diagnostics)
        .animation(Gr.spring, value: game.paused)
        .animation(Gr.spring, value: moreOpen)
    }

    private func flightStick(in frame: CGRect) -> some View {
        let size = frame.width
        let travel = size * 0.34
        return ZStack {
            Circle().fill(Gr.tile)
            Circle().strokeBorder(.white.opacity(0.26), lineWidth: 1.5)
            ForEach(0..<4) { i in
                Capsule().fill(.white.opacity(0.55))
                    .frame(width: 2, height: size * 0.08)
                    .offset(y: -size * 0.41)
                    .rotationEffect(.degrees(Double(i) * 90))
            }
            Circle().fill(stickInput == .zero ? Gr.cream : Gr.amber)
                .frame(width: size * 0.32, height: size * 0.32)
                .offset(x: CGFloat(stickInput.x) * travel, y: CGFloat(stickInput.y) * travel)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($stickInput) { drag, input, _ in
            let x = drag.location.x - size / 2
            let y = drag.location.y - size / 2
            let scale = max(travel, hypot(x, y))
            input = SIMD2(Float(x / scale), Float(y / scale))
            link.setFlightStick(input)
        })
        .accessibilityElement()
        .accessibilityLabel("Pitch and yaw")
        .accessibilityHint("Push up to pitch down. Move sideways to turn. Tilt to roll.")
        .offset(x: frame.minX, y: frame.minY)
    }

    private func rocketControls(in center: CGRect) -> some View {
        let available = center.height - 226
        let stacked = available >= 112 && !diagnostics
        let reserve = game.supportsStick && stickMode ? stickFrame(in: center).width + 10 : 0
        let width = stacked ? min(164, (center.width - 10) / 2) : min(320, center.width - reserve)
        let height = stacked ? min(186, available) : min(66, max(46, available - 72))
        return jets(stacked: stacked, width: width, height: height)
            .offset(x: center.minX, y: center.maxY - height)
    }

    private func jets(stacked: Bool, width: CGFloat, height: CGFloat) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let span = stacked ? height : width
        let gap = min(30, span * 0.15)
        let split = span * (stacked ? 0.40 : 0.45)

        // The artwork has a gap, but the hold pads meet. A tap in the gap favors Fly.
        return layout {
            rocketButton("BOOST", icon: "chevron.right.2", held: $boosting,
                         edge: stacked ? .bottom : .trailing, inset: gap * 0.25, send: link.setBoost)
                .frame(width: stacked ? width : split, height: stacked ? split : height)
            rocketButton("FLY", icon: "chevron.up.2", held: $flying,
                         edge: stacked ? .top : .leading, inset: gap * 0.75, send: link.setFly)
                .frame(width: stacked ? width : span - split, height: stacked ? span - split : height)
        }
        .frame(width: width, height: height)
        .onDisappear { releaseJets() }
    }

    private func rocketButton(_ name: String, icon: String, held: Binding<Bool>,
                              edge: Edge.Set, inset: CGFloat, send: @escaping (Bool) -> Void) -> some View {
        let lift = name == "FLY"
        return HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 13, weight: .black))
            Text(name).font(Gr.display(lift ? 18 : 15)).lineLimit(1).minimumScaleFactor(0.7)
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(held.wrappedValue || lift ? Gr.ink : .white)
            .background(held.wrappedValue ? Gr.amber : (lift ? Gr.cream : Gr.tile),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .scaleEffect(held.wrappedValue ? 0.96 : 1)
            .animation(Gr.snap, value: held.wrappedValue)
            .padding(edge, inset)
            .overlay {
                HoldPad { down in
                    held.wrappedValue = down
                    send(down)
                    if down { haptics.tap() }
                }
            }
            .accessibilityLabel(name)
            .accessibilityHint("Hold to fire")
    }

    private func centerColumn(stickInset: CGFloat) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 12) {
                topRow
                    .frame(height: 104)
                Spacer(minLength: 0)
            }
            driveDeck(stickInset: stickInset)
                .padding(.top, 116)
                .opacity(game.paused ? 0 : (moreOpen ? 0.15 : 1))
                .offset(y: game.paused ? 16 : 0)
                .allowsHitTesting(!game.paused && !moreOpen)
            moreTray
                .frame(maxHeight: .infinity, alignment: .bottom)
                .offset(y: moreOpen && !game.paused ? 0 : 200)
                .opacity(moreOpen && !game.paused ? 1 : 0)
                .allowsHitTesting(moreOpen && !game.paused)
            pauseCard
                .padding(.top, 116)
                .scaleEffect(game.paused ? 1 : 0.96)
                .opacity(game.paused ? 1 : 0)
                .allowsHitTesting(game.paused)
        }
        .animation(Gr.spring, value: game.paused)
        .animation(Gr.spring, value: moreOpen)
        .clipped()
    }

    private var topRow: some View {
        HStack(spacing: 10) {
            pauseTile.frame(width: 96, height: 104)
            TimelineView(.animation) { _ in
                TiltGauge(angle: link.currentSteer())
            }
            .frame(maxWidth: .infinity)
            rewindTile.frame(width: 96, height: 104)
        }
    }

    private var pauseTile: some View {
        Button {
            link.pressPause()
            haptics.tap()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: game.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 24, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(game.paused ? "RESUME" : "PAUSE")
                    .font(Gr.display(13))
            }
            .foregroundStyle(game.paused ? Color(red: 0.024, green: 0.149, blue: 0.082) : .white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(game.paused ? Gr.green : Gr.tile))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(GrPress())
    }

    private var rewindTile: some View {
        let rewindOn = rewind.held || game.rewinding
        return VStack(spacing: 6) {
            Image(systemName: "backward.fill")
                .font(.system(size: 24, weight: .bold))
            Text(rewindOn ? "REWINDING" : "REWIND")
                .font(Gr.display(13))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(rewindOn ? "RELEASE TO PLAY" : "HOLD")
                .font(Gr.mono(9))
                .tracking(0.8)
                .opacity(0.7)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(rewindOn ? Gr.ink : .white)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(rewindOn ? Color.white : Gr.tile))
        .scaleEffect(rewindOn ? 0.96 : 1)
        .animation(Gr.snap, value: rewindOn)
        .overlay {
            HoldPad { setRewinding($0) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("REWIND")
    }

    private func driveDeck(stickInset: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                viewButton.frame(height: 62)
                resetViewButton.frame(maxWidth: 160)
            }
            statusRow
            if diagnostics {
                diagnosticsGrid
                    .padding(.trailing, stickInset)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
            Spacer(minLength: 0)
        }
        .animation(Gr.spring, value: diagnostics)
    }

    private var viewButton: some View {
        Button {
            link.pressNextView()
            haptics.tap()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "camera")
                    .font(.system(size: 19, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("VIEW")
                        .font(Gr.display(14))
                    Text(viewName)
                        .font(Gr.mono(10))
                        .tracking(1)
                        .foregroundStyle(Gr.amber)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.opacity)
                        .animation(Gr.snap, value: viewName)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Gr.tile))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(GrPress(scale: 0.95))
    }

    private var resetViewButton: some View {
        Button {
            link.pressCameraReset()
            haptics.tap()
            withAnimation(Gr.spring) { resetSpin -= 360 }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 17, weight: .bold))
                    .rotationEffect(.degrees(resetSpin))
                Text("RESET VIEW")
                    .font(Gr.display(14))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 12)
            .frame(height: 62)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Gr.tile))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(GrPress(scale: 0.95))
    }

    private var viewName: String {
        if !game.watching.isEmpty { return "WATCHING \(game.watching.uppercased())" }
        return game.camera.isEmpty ? "NEXT CAMERA" : game.camera.uppercased()
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let s = link.snapshot()
                HStack(spacing: 8) {
                    Circle()
                        .fill(s.linked ? Gr.green : Gr.amber)
                        .frame(width: 8, height: 8)
                    if game.frozenAfterRewind {
                        Text("PRESS THROTTLE TO RESUME")
                            .foregroundStyle(Gr.green)
                    } else if s.linked {
                        Text("CONNECTED")
                        Text((link.linkName.map { "· \($0) " } ?? "") + String(format: "· %.0f MS", s.rttP50Ms))
                            .foregroundStyle(Gr.dim)
                    } else {
                        Text(s.disconnected ? "DISCONNECTED · TAP TO RECONNECT" : s.state.uppercased())
                            .foregroundStyle(Gr.dim)
                            .truncationMode(.middle)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .font(Gr.mono(11))
            .tracking(0.8)
            .contentShape(Rectangle())
            .onTapGesture {
                haptics.tap()
                openConnection()
            }
            .onLongPressGesture { enteringHost = true }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows how the phone is connected")
            Spacer(minLength: 4)
            Button {
                haptics.tap()
                moreOpen.toggle()
            } label: {
                Text("••• MORE")
                    .font(Gr.mono(11))
                    .tracking(1)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(Capsule().fill(Gr.tile))
                    .contentShape(Capsule())
            }
            .buttonStyle(GrPress())
        }
        .frame(height: 30)
    }

    private var diagnosticsGrid: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let s = link.snapshot()
            Grid(horizontalSpacing: 16, verticalSpacing: 2) {
                GridRow {
                    stat("SEND / ECHO", String(format: "%.0f / %.0f HZ", s.sendRate, s.echoRate))
                    stat("RTT P50/P95", String(format: "%.1f / %.1f MS", s.rttP50Ms, s.rttP95Ms))
                }
                GridRow {
                    stat("HAPTICS", haptics.status().uppercased())
                    stat("MOTION", s.motionAvailable ? "100 HZ" : "OFF · STEER 0")
                }
                let latencies = link.linkLatencies()
                if !latencies.isEmpty {
                    GridRow {
                        stat("INPUT P50/P99", latencies.map { String(format: "%@ %.1f/%.1f", $0.link.title, $0.p50Ms, $0.p99Ms) }.joined(separator: " · ") + " MS")
                            .gridCellColumns(2)
                    }
                }
                if !game.aiText.isEmpty {
                    GridRow {
                        stat("AI", game.aiText.uppercased())
                            .gridCellColumns(2)
                    }
                }
            }
            .font(Gr.mono(10))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.1)))
        }
    }

    private func stat(_ name: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(Gr.dim).fixedSize()
            Spacer(minLength: 4)
            Text(value).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private var moreTray: some View {
        VStack(spacing: 8) {
            HStack {
                Text("MORE")
                    .font(Gr.mono(10))
                    .tracking(1.4)
                    .foregroundStyle(Gr.dim)
                Spacer()
                Button {
                    haptics.tap()
                    moreOpen = false
                } label: {
                    Text("CLOSE")
                        .font(Gr.mono(11))
                        .tracking(1)
                        .foregroundStyle(Gr.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(GrPress())
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                trayButton("CENTER", "scope") { link.recenter() }
                trayButton("RESET CAR", "arrow.counterclockwise.circle") { link.pressReset() }
                Menu {
                    Button("Start race", systemImage: "flag.checkered") { tuning.go(to: "race"); moreOpen = false }
                    Button("AI hot lap (Alien)", systemImage: "stopwatch") { tuning.go(to: "hotlap"); moreOpen = false }
                    Button("AI hot lap (race level)", systemImage: "stopwatch") { tuning.go(to: "hotlap_level"); moreOpen = false }
                    Button("Free drive", systemImage: "car") { tuning.go(to: "track"); moreOpen = false }
                } label: {
                    trayTile("RACE", "flag.checkered", on: false)
                }
                trayButton("LINE", "point.topleft.down.to.point.bottomright.curvepath", on: game.line, closes: false) {
                    link.sendCommand(["op": "racing_line"])
                }
                Menu {
                    Button("Next car", systemImage: "chevron.right") { link.sendCommand(["op": "watch", "dir": 1]) }
                    Button("Previous car", systemImage: "chevron.left") { link.sendCommand(["op": "watch", "dir": -1]) }
                    Button("My car", systemImage: "person.fill") { link.sendCommand(["op": "watch", "dir": 0]) }
                    Divider()
                    Button(game.overlay ? "Hide planner" : "Show planner", systemImage: "point.3.connected.trianglepath.dotted") {
                        link.sendCommand(["op": "overlay"])
                    }
                } label: {
                    trayTile("WATCH", "binoculars", on: !game.watching.isEmpty || game.overlay)
                } primaryAction: {
                    haptics.tap()
                    link.sendCommand(["op": "watch", "dir": 1])
                }
                trayButton("PAIR", "qrcode.viewfinder") { scanning = true }
                trayButton("SETTINGS", "gearshape") { showingSettings = true }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(white: 0.118).opacity(0.97))
                .shadow(color: .black.opacity(0.5), radius: 15, y: -12)
        )
    }

    private func trayTile(_ title: String, _ symbol: String, on: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(Gr.mono(10))
                .tracking(0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(on ? Gr.ink : .white)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? Color.white : Color(white: 0.173)))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func trayButton(_ title: String, _ symbol: String, on: Bool = false, closes: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            haptics.tap()
            action()
            if closes { moreOpen = false }
        } label: {
            trayTile(title, symbol, on: on)
        }
        .buttonStyle(GrPress())
    }

    private var pauseCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("PAUSED")
                    .font(Gr.display(19))
                if let history = game.history {
                    Text(String(format: "%.1f S OF REWIND HISTORY", history))
                        .font(Gr.mono(10))
                        .tracking(1)
                        .foregroundStyle(Gr.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
            }
            if game.rewinding || game.frozenAfterRewind || !game.aiText.isEmpty {
                Text(game.rewinding ? "REWINDING" : (game.frozenAfterRewind ? "PRESS THROTTLE TO RESUME" : game.aiText.uppercased()))
                    .font(Gr.mono(10))
                    .tracking(0.6)
                    .foregroundStyle(game.rewinding ? .white : (game.frozenAfterRewind ? Gr.green : Gr.dim))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Button {
                link.pressPause()
                haptics.tap()
            } label: {
                Text("RESUME")
                    .font(Gr.display(16))
                    .foregroundStyle(Gr.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule().fill(Color.white))
                    .contentShape(Capsule())
            }
            .buttonStyle(GrPress(scale: 0.96))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                pauseButton(game.race ? "RESTART RACE" : "START RACE") { tuning.go(to: "race") }
                pauseButton("MAIN MENU", enabled: game.menu != nil) { menu.open() }
                pauseButton("RACING LINE", on: game.line) { link.sendCommand(["op": "racing_line"]) }
                pauseButton("TUNE THE CAR") { tuningOpen = true }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Gr.well))
    }

    private func pauseButton(_ title: String, on: Bool = false, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            haptics.tap()
            action()
        } label: {
            Text(title)
                .font(Gr.mono(12))
                .tracking(1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(on ? Gr.ink : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(Capsule().fill(on ? Color.white : Color(white: 0.165)))
                .contentShape(Capsule())
        }
        .buttonStyle(GrPress())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private var lookBackButton: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 20, weight: .bold))
            VStack(alignment: .leading, spacing: 2) {
                Text(lookingBack ? "LOOKING BACK" : "LOOK BACK")
                    .font(Gr.display(14))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(lookingBack ? "RELEASE" : "HOLD")
                    .font(Gr.mono(10))
                    .tracking(1)
                    .opacity(0.7)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(lookingBack ? Gr.ink : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(lookingBack ? Gr.amber : Gr.tile))
        .scaleEffect(lookingBack ? 0.96 : 1)
        .animation(Gr.snap, value: lookingBack)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !lookingBack {
                        lookingBack = true
                        link.setLookBack(true)
                        haptics.tap()
                    }
                }
                .onEnded { _ in
                    lookingBack = false
                    link.setLookBack(false)
                }
        )
        .accessibilityLabel("LOOK BACK")
    }

    private static let lookBlue = Color(red: 0.184, green: 0.42, blue: 1)

    private func lookPad(hintLines: Int = 1) -> some View {
        let on = look.holding || look.locked
        let title: String
        let hint: String
        if look.locked {
            title = "Look locked"
            hint = "TAP TO UNLOCK"
        } else if look.lockSliding {
            title = "Pull to lock"
            hint = "LIFT TO CANCEL"
        } else if look.glancing || look.holding {
            title = "Looking"
            hint = "PULL DOWN TO LOCK"
        } else {
            title = "Look around"
            hint = "DRAG · PULL DOWN TO LOCK"
        }
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(on ? Self.lookBlue : Gr.tile)
            Canvas { ctx, size in
                var dots = Path()
                var y: CGFloat = 5
                while y < size.height {
                    var x: CGFloat = 5
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                        x += 10
                    }
                    y += 10
                }
                ctx.fill(dots, with: .color(.white.opacity(on ? 0.3 : 0.1)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            HStack(spacing: 10) {
                Image(systemName: look.locked ? "lock.fill" : "rotate.3d")
                    .font(.system(size: 19, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Gr.display(14))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(hint)
                        .font(Gr.mono(9))
                        .tracking(0.6)
                        .opacity(0.75)
                        .lineLimit(hintLines)
                }
                .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 14)
        }
        .animation(.easeOut(duration: 0.15), value: on)
    }

    private func lookLock(pad: CGRect, target: CGRect, area: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            if look.locked {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Self.lookBlue, lineWidth: 3)
                    .frame(width: area.width + 10, height: area.height + 10)
                    .offset(x: area.minX - 5, y: area.minY - 5)
                Text("DRAG TO LOOK · PINCH TO ZOOM")
                    .font(Gr.mono(10))
                    .tracking(0.8)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Capsule().fill(Self.lookBlue))
                    .fixedSize()
                    .frame(width: area.width, alignment: .center)
                    .offset(x: area.minX, y: area.maxY - 8)
            }
            if look.holding && !look.locked {
                lockTrack(pad: pad, target: target)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.15), value: look.locked)
        .animation(.easeOut(duration: 0.15), value: look.holding)
    }

    private func lockTrack(pad: CGRect, target: CGRect) -> some View {
        let top = pad.maxY + 4
        let bottom = target.midY
        let puck: CGFloat = 30
        let travel = bottom - pad.midY
        let active = look.lockSliding
        return ZStack(alignment: .topLeading) {
            Capsule()
                .fill(Color.white.opacity(active ? 0.35 : 0.18))
                .frame(width: 6, height: max(bottom - top, 0))
                .offset(x: pad.midX - 3, y: top)
            Circle()
                .fill(active ? Self.lookBlue.opacity(0.4 + 0.6 * look.lockProgress) : Color.black.opacity(0.8))
                .overlay { Circle().strokeBorder(Self.lookBlue, lineWidth: 2) }
                .overlay {
                    Image(systemName: look.lockProgress > 0.85 ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 18, weight: .bold))
                }
                .frame(width: target.width, height: target.height)
                .offset(x: target.minX, y: target.minY)
            if active {
                Circle()
                    .fill(Color.white)
                    .overlay {
                        Circle().strokeBorder(Gr.ink, lineWidth: 3)
                    }
                    .frame(width: puck, height: puck)
                    .offset(x: pad.midX - puck / 2, y: pad.midY + travel * look.lockProgress - puck / 2)
            }
            Text("PULL TO LOCK")
                .font(Gr.mono(9))
                .tracking(0.8)
                .padding(.horizontal, 8)
                .frame(height: 18)
                .background(Capsule().fill(Color.black.opacity(0.7)))
                .fixedSize()
                .frame(width: 120)
                .offset(x: target.midX - 60, y: target.maxY + 4)
        }
    }

    private func releaseJets() {
        boosting = false
        flying = false
        link.setBoost(false)
        link.setFly(false)
        link.setFlightStick(stickMode ? .zero : nil)
    }

    private func openConnection() {
        releaseInputs()
        if savedPayload == nil && !link.snapshot().linked {
            welcoming = true
        } else {
            connectionOpen = true
        }
    }

    private func releaseInputs() {
        releaseJets()
        link.setThrottle(0)
        link.setBrake(0)
        setRewinding(false)
        lookingBack = false
        link.setLookBack(false)
        look = LookUI()
        lookResets += 1
        moreOpen = false
        link.setOrbit(held: false, glance: false, yaw: 0, pitch: 0, zoom: 1)
    }

    private var savedPayload: PairingPayload? {
        if !savedRoom.isEmpty, let signal = URL(string: savedSignal) {
            return PairingPayload(room: savedRoom, signal: signal)
        }
        let hosts = savedHosts.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        let identity = HostIdentity(id: savedHostId, key: savedHostKey)
        guard !hosts.isEmpty || identity != nil, let port = UInt16(exactly: savedPort) else { return nil }
        return PairingPayload(hosts: hosts, port: port, identity: identity)
    }

    private func apply(_ payload: PairingPayload) {
        savedHosts = payload.hosts.joined(separator: ",")
        savedPort = Int(payload.port)
        savedHostId = payload.identity?.idHex ?? ""
        savedHostKey = payload.identity?.keyHex ?? ""
        savedRoom = payload.room ?? ""
        savedSignal = payload.signal?.absoluteString ?? ""
        scanning = false
        welcoming = false
        link.pair(payload)
    }

    private func setOrbit(_ g: OrbitGesture) {
        if g.ui.holding && !look.holding { haptics.tap() }
        if g.ui.locked && !look.locked { haptics.lockClick() }
        if !g.ui.locked && look.locked { haptics.tap() }
        if look != g.ui { look = g.ui }
        link.setOrbit(held: g.held, glance: g.glance, yaw: g.yaw, pitch: g.pitch, zoom: g.zoom)
    }

    private func setRewinding(_ held: Bool) {
        let started = held && !rewind.held
        rewind.set(held, navigation: game.navigation)
        link.setRewind(held)
        if started { haptics.tap() }
    }
}

private extension View {
    func placed(_ rect: CGRect) -> some View {
        frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY)
    }
}

struct TiltGauge: View {
    let angle: Double
    var scale: CGFloat = 1

    var body: some View {
        let degrees = angle * 180 / .pi
        VStack(spacing: 0) {
            GeometryReader { g in
                let r = min(g.size.width / 2 - 8, g.size.height - 6)
                let c = CGPoint(x: g.size.width / 2, y: g.size.height + r * 0.05)
                let a = Angle.degrees(-90 + max(min(degrees * 2, 80), -80))
                ZStack {
                    ForEach(0..<17, id: \.self) { k in
                        let t = Angle.degrees(-170 + Double(k) * 10)
                        Circle()
                            .fill(Color(white: 0.3))
                            .frame(width: 3.5, height: 3.5)
                            .position(x: c.x + cos(t.radians) * r, y: c.y + sin(t.radians) * r)
                    }
                    Path { p in
                        p.move(to: CGPoint(x: c.x, y: c.y - r - 9))
                        p.addLine(to: CGPoint(x: c.x, y: c.y - r + 1))
                    }
                    .stroke(Color.white, lineWidth: 2)
                    Circle()
                        .fill(Gr.amber)
                        .frame(width: 16, height: 16)
                        .shadow(color: Gr.amber.opacity(0.6), radius: 6)
                        .position(x: c.x + cos(a.radians) * r, y: c.y + sin(a.radians) * r)
                }
            }
            .frame(height: 42 * scale)
            Text(String(format: "%@%.1f°", degrees >= 0 ? "+" : "−", abs(degrees)))
                .font(Gr.display(36 * scale))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("TILT")
                .font(Gr.mono(10))
                .tracking(1.5)
                .foregroundStyle(Color(white: 0.55))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "Tilt %.1f degrees", degrees))
    }
}
