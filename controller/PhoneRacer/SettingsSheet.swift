import SwiftUI

enum FlightControls: String {
    case absolute, relative, imu

    var detail: String {
        switch self {
        case .absolute: "Use the stick for pitch and yaw. Roll is neutral at steering center."
        case .relative: "Use the stick for pitch and yaw. Roll is neutral at the angle you held at takeoff."
        case .imu: "Tilt and turn the phone for pitch, roll and yaw. Your grip at takeoff sets neutral."
        }
    }
}

struct SettingsSheet: View {
    let tuning: TuningStore
    let menu: MenuStore
    let menuAvailable: Bool
    @Binding var flightControls: FlightControls
    let onConnection: () -> Void
    let onPair: () -> Void
    let onMainMenu: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("diagnostics") private var diagnostics = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Flight controls", selection: $flightControls) {
                        Text("Stick · Absolute").tag(FlightControls.absolute)
                        Text("Stick · Relative").tag(FlightControls.relative)
                        Text("Full IMU").tag(FlightControls.imu)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    header("Roadster flight controls")
                } footer: {
                    footer(flightControls.detail)
                }
                Section {
                    NavigationLink {
                        TuningView(store: tuning, menu: menu, onDone: { dismiss() })
                    } label: {
                        row("Advanced tuning", "slider.horizontal.3")
                    }
                } header: {
                    header("Car")
                } footer: {
                    footer("Live car, AI and world parameters on the computer.")
                }
                Section {
                    Button {
                        onConnection()
                    } label: {
                        row("Connection", "cable.connector")
                    }
                    Button {
                        onPair()
                    } label: {
                        row("Pair with a computer", "qrcode.viewfinder")
                    }
                    if menuAvailable {
                        Button {
                            onMainMenu()
                            dismiss()
                        } label: {
                            row("Main menu", "house")
                        }
                    }
                } header: {
                    header("Computer")
                }
                Section {
                    Toggle(isOn: $diagnostics) {
                        row("Diagnostics", "waveform.path.ecg")
                    }
                    .tint(Gr.green)
                } header: {
                    header("Controller")
                } footer: {
                    footer("Shows send and echo rates, round trip times, the delay from your touch to the game on each link, haptics and motion under the camera buttons.")
                }
                Section {
                    Link(destination: AppLinks.support) {
                        row("Help", "questionmark.circle")
                    }
                    Button {
                        openURL(AppLinks.email) { opened in
                            // Without a mail app, the support page still has the address.
                            if !opened { openURL(AppLinks.support) }
                        }
                    } label: {
                        row("Contact support", "envelope")
                    }
                    Link(destination: AppLinks.privacy) {
                        row("Privacy policy", "hand.raised")
                    }
                } header: {
                    header("About")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Gr.ground)
            .listRowBackground(Gr.tile)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("SETTINGS")
                        .font(Gr.display(15))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("DONE")
                            .font(Gr.display(13))
                            .tracking(1)
                    }
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
    }

    private func row(_ title: String, _ symbol: String) -> some View {
        Label {
            Text(title)
                .font(Gr.title(15, heavy: false))
                .foregroundStyle(.white)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Gr.amber)
        }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Gr.mono(10))
            .tracking(1.4)
            .foregroundStyle(Gr.dim)
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(Gr.title(12, heavy: false))
            .foregroundStyle(Gr.faint)
    }
}
