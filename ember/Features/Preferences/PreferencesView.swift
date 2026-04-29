import SwiftUI

/// Preferences mirrors the menu controls for users who prefer a persistent window while tuning fade behavior.
struct PreferencesView: View {
    @ObservedObject var model: EmberAppModel

    var body: some View {
        Form {
            Section("Dimming") {
                Toggle(
                    "Enable below-minimum mode",
                    isOn: Binding(
                        get: { model.preferences.isEnabled },
                        set: model.setEnabled
                    )
                )

                Picker(
                    "Dim Level",
                    selection: Binding(
                        get: { model.preferences.dimLevel },
                        set: model.setDimLevel
                    )
                ) {
                    ForEach(SubMinimumLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.segmented)

                Button("Recalibrate") {
                    model.recalibrate()
                }
            }

            Section("System") {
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

                if !model.accessibilityTrusted {
                    Button("Open Accessibility Prompt") {
                        model.requestAccessibilityPermission()
                    }
                }
            }

            Section("Status") {
                Text(model.statusMessage)
                    .foregroundStyle(.secondary)
            }

            Section("Diagnostics") {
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

                    Button("Copy diagnostics") {
                        model.copyDiagnostics()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 460, height: 560)
        .onAppear {
            model.refreshPermissionStatus()
            model.refreshDiagnostics()
        }
    }

    /// Keeping the preference diagnostics in the same order as the menu prevents mismatched debug reports.
    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
