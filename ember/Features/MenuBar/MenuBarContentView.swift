import AppKit
import SwiftUI

/// Menu content stays compact because detailed controls can interrupt the active dimming cadence.
struct MenuBarContentView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: EmberAppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(
                "Enable below-minimum mode",
                isOn: Binding(
                    get: { model.preferences.isEnabled },
                    set: model.setEnabled
                )
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Dim Level")
                    Spacer()
                    Text(model.preferences.dimLevel.displayName)
                        .foregroundStyle(.secondary)
                }

                Slider(value: dimLevelBinding, in: 0...1)
            }

            Divider()

            Button {
                openSettingsWindow()
            } label: {
                Text("Settings...")
            }
            .keyboardShortcut(",", modifiers: .command)

            HStack {
                Spacer()
                Button("Quit") {
                    model.quit()
                }
            }
        }
        .frame(width: 260)
        .padding()
    }

    /// Activating the app brings the real settings window forward instead of leaving it behind the menu extra.
    private func openSettingsWindow() {
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Continuous slider movement interpolates timing while labels snap to the closest named anchor.
    private var dimLevelBinding: Binding<Double> {
        Binding(
            get: {
                model.preferences.dimLevelPosition
            },
            set: { value in
                model.setDimLevelPosition(value)
            }
        )
    }
}
