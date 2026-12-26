import SwiftUI

/// The game owns focus and selection. The phone only needs to know which
/// panel is active so it can offer the right shortcuts.
struct NavigationPad: View {
    let panel: String
    let store: MenuStore
    let roadster: Bool
    let link: ControllerLink
    let haptics: HapticsPlayer
    let onSettings: () -> Void
    let onRewind: (Bool) -> Void
    @State private var naming = false
    @State private var name = ""

    private func startNaming() {
        name = store.track?.name ?? ""
        naming = true
    }

    private func send(_ action: String, held: Bool = false) {
        haptics.tap()
        var message: [String: Any] = ["op": "menu_nav", "panel": panel, "action": action]
        if held { message["held"] = true }
        link.sendCommand(message)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            HStack(spacing: width * 0.03) {
                ArrowPad { send($0, held: $1) }
                    .id(panel) // A held arrow must not carry on into the next panel.
                    .frame(width: width * 0.42)
                VStack(spacing: 8) {
                    Button(action: onSettings) {
                        Image(systemName: "iphone.gen3")
                            .font(.title2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Controller settings")
                    shortcuts
                }
                .font(Gr.title(15))
                .foregroundStyle(Gr.soft)
                .frame(maxWidth: .infinity)
                // The two buttons fill the right side, for a thumb that finds them by feel.
                VStack(spacing: 12) {
                    Button {
                        if panel == "rename" { startNaming() } else { send("select") }
                    } label: {
                        Text(["layout", "tuning"].contains(panel) ? "Save" : panel == "rename" ? "Type" : "Select")
                            .font(Gr.display(28))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .foregroundStyle(Gr.ink)
                            .background(Gr.amber, in: RoundedRectangle(cornerRadius: 22))
                    }
                    Button { send("back") } label: {
                        Text(panel == "pause" ? "Resume" : "Back")
                            .font(Gr.display(22))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Gr.tile, in: RoundedRectangle(cornerRadius: 22))
                    }
                    .frame(height: geo.size.height * 0.36)
                }
                .padding(.vertical, 10)
                .frame(width: width * 0.3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(.white)
        .buttonStyle(GrPress())
        // The game asks for a name, and the phone is the keyboard.
        .onChange(of: panel, initial: true) { _, next in
            if next == "rename" { startNaming() } else { naming = false }
        }
        .alert("Rename track", isPresented: $naming) {
            TextField("Track name", text: $name)
                .textInputAutocapitalization(.words)
            Button("Save") { store.renameTrack(store.state.track, to: name) }
            Button("Cancel", role: .cancel) { send("back") }
        }
    }

    private func shortcut(_ label: String, _ action: String) -> some View {
        Button { send(action) } label: { chip(Text(label)) }
    }

    private func chip(_ label: some View) -> some View {
        label
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 54)
            .background(Gr.well, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var shortcuts: some View {
        switch panel {
        case "car":
            shortcut("Settings", "settings")
            shortcut("Lineup", "lineup")
            shortcut("Wheels", "rims")
            shortcut("Tune", "tune")
        case "track":
            shortcut("Settings", "settings")
            if store.track?.drawn == true {
                shortcut("Rename", "rename")
                shortcut("Delete", "delete")
            }
        case "mode":
            shortcut("Settings", "settings")
        case "rims":
            shortcut("View", "view")
            if store.state.car == "roadster" {
                shortcut("Brakes", "brakes")
                shortcut("Color", "color")
            }
        case "tuning":
            shortcut("Next section", "category")
            shortcut("View", "view")
            shortcut("Reset", "reset")
            shortcut("Reset section", "reset_section")
        case "layout":
            shortcut("Next", "next")
            shortcut("Larger", "plus")
            shortcut("Smaller", "minus")
            shortcut("Reset", "reset")
            shortcut("Reset all", "reset_all")
        case "pause":
            chip(Label("Rewind", systemImage: "backward.fill"))
                .overlay { HoldPad { onRewind($0) } }
            if roadster { shortcut("Display", "display") }
        default:
            EmptyView()
        }
    }
}
