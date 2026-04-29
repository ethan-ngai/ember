import SwiftUI

/// Menu content stays compact because this is a background utility users should be able to adjust quickly.
struct MenuBarContentView: View {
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

                Slider(value: dimLevelBinding, in: 0...2, step: 1)
            }

            Divider()

            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { model.preferences.launchAtLogin },
                    set: model.setLaunchAtLogin
                )
            )

            Toggle(
                "Pause on Battery Saver",
                isOn: Binding(
                    get: { model.preferences.pauseOnBatterySaver },
                    set: model.setPauseOnBatterySaver
                )
            )

            HStack {
                Button("Recalibrate") {
                    model.recalibrate()
                }

                Spacer()

                Button("Quit") {
                    model.quit()
                }
            }

            if !model.accessibilityTrusted {
                Button("Open Accessibility Prompt") {
                    model.requestAccessibilityPermission()
                }
            }

            Divider()

            diagnosticsSection

            Text(model.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 260)
        .padding()
        .onAppear {
            model.refreshPermissionStatus()
        }
    }

    /// The slider maps onto named levels so the UI feels continuous without exposing misleading percentages.
    private var dimLevelBinding: Binding<Double> {
        Binding(
            get: {
                Double(SubMinimumLevel.allCases.firstIndex(of: model.preferences.dimLevel) ?? 1)
            },
            set: { value in
                let index = min(max(Int(value.rounded()), 0), SubMinimumLevel.allCases.count - 1)
                model.setDimLevel(SubMinimumLevel.allCases[index])
            }
        )
    }

    /// Menu diagnostics stay terse so the same fields can be copied into hardware comparison notes.
    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Diagnostics")
                .font(.headline)

            diagnosticRow("CoreBrightness available", model.diagnostics.coreBrightnessAvailable ? "true" : "false")
            diagnosticRow("IOKit kbd-backlight available", model.diagnostics.iokitKeyboardBacklightAvailable ? "true" : "false")
            diagnosticRow("IOKit high-period", model.diagnostics.highPeriod.map(String.init) ?? "nil")
            diagnosticRow("IOKit low-period", model.diagnostics.lowPeriod.map(String.init) ?? "nil")
            diagnosticRow("IOKit enabled", model.diagnostics.enabled.map { $0 ? "1" : "0" } ?? "nil")
            diagnosticRow("Active backend", model.diagnostics.activeBackend)
            diagnosticRow("Current level", model.diagnostics.currentLevel.map { String(format: "%.4f", $0) } ?? "nil")
            diagnosticRow("Is active", model.diagnostics.isActive ? "true" : "false")

            HStack {
                Button("Refresh diagnostics") {
                    model.refreshDiagnostics()
                }

                Spacer()

                Button("Copy diagnostics") {
                    model.copyDiagnostics()
                }
            }
        }
        .font(.caption)
    }

    /// Fixed labels make scan-by-eye comparison easier when values change between refreshes.
    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
