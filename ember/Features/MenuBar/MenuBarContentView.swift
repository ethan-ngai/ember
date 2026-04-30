import AppKit
import SwiftUI

/// Menu content stays compact because this is a background utility users should be able to adjust quickly.
struct MenuBarContentView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: EmberAppModel
    @State private var isCalibrationExpanded = false
    @State private var isDiagnosticsExpanded = false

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

                Slider(value: dimLevelBinding, in: 0...Double(SubMinimumLevel.allCases.count - 1), step: 1)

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

            Toggle(
                "Advanced Tuning",
                isOn: Binding(
                    get: { model.preferences.advancedTuningEnabled },
                    set: model.setAdvancedTuningEnabled
                )
            )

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

            if model.preferences.advancedTuningEnabled {
                Divider()

                DisclosureGroup("Calibration", isExpanded: $isCalibrationExpanded) {
                    calibrationSection
                }

                DisclosureGroup("Diagnostics", isExpanded: $isDiagnosticsExpanded) {
                    diagnosticsSection
                }
            }

            Text(model.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 320)
        .padding()
    }

    /// The menu-bar agent needs explicit activation or the settings window can open behind other apps.
    private func openSettingsWindow() {
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Live calibration stays tucked away because these controls are only useful while tuning hardware-specific behavior.
    private var calibrationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Dimmer") {
                    model.adjustCurrentLevelTiming(deltaMs: 6)
                }

                Button("Smoother") {
                    model.adjustCurrentLevelTiming(deltaMs: -6)
                }

                Spacer()

                Button("Reset") {
                    model.resetCurrentLevelTiming()
                }
            }

            knobSlider(
                title: "Anchor brightness",
                value: Binding(
                    get: { model.currentLevelProfile.anchorBrightness },
                    set: { newValue in
                        model.updateCurrentLevelProfile { $0.anchorBrightness = newValue }
                    }
                ),
                range: HoldProfileRange.anchorBrightness,
                format: { String(format: "%.4f", $0) }
            )

            knobSlider(
                title: "Anchor hold (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.interruptDelayMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.interruptDelayMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.interruptDelayMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Cycle interval (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.correctionIntervalMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.correctionIntervalMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.correctionIntervalMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Fade speed",
                value: int32Binding(
                    get: { model.currentLevelProfile.fadeSpeed },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.fadeSpeed = newValue } }
                ),
                range: doubleRange(HoldProfileRange.fadeSpeed),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Timer leeway (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.timerLeewayMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.timerLeewayMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.timerLeewayMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Fade delay → reanchor (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.fadeDelayBeforeReanchorMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.fadeDelayBeforeReanchorMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.fadeDelayBeforeReanchorMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Reanchor strength",
                value: Binding(
                    get: { model.currentLevelProfile.reanchorStrength },
                    set: { newValue in
                        model.updateCurrentLevelProfile { $0.reanchorStrength = newValue }
                    }
                ),
                range: HoldProfileRange.reanchorStrength,
                format: { String(format: "%.2f", $0) }
            )

            knobSlider(
                title: "Correction count",
                value: intBinding(
                    get: { model.currentLevelProfile.correctionCount },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.correctionCount = newValue } }
                ),
                range: doubleRange(HoldProfileRange.correctionCount),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Correction spacing (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.correctionSpacingMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.correctionSpacingMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.correctionSpacingMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Jitter (± ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.jitterMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.jitterMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.jitterMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            HStack {
                Text("Dimming curve")
                Spacer()
                Picker(
                    "",
                    selection: Binding(
                        get: { model.currentLevelProfile.dimmingCurve },
                        set: { newValue in model.updateCurrentLevelProfile { $0.dimmingCurve = newValue } }
                    )
                ) {
                    ForEach(DimmingCurve.allCases) { curve in
                        Text(curve.displayName).tag(curve)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            HStack {
                Text("Pulse shape")
                Spacer()
                Picker(
                    "",
                    selection: Binding(
                        get: { model.currentLevelProfile.microPulseShape },
                        set: { newValue in model.updateCurrentLevelProfile { $0.microPulseShape = newValue } }
                    )
                ) {
                    ForEach(MicroPulseShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            knobSlider(
                title: "Target avg brightness",
                value: Binding(
                    get: { model.currentLevelProfile.targetAverageBrightness },
                    set: { newValue in model.updateCurrentLevelProfile { $0.targetAverageBrightness = newValue } }
                ),
                range: HoldProfileRange.targetAverageBrightness,
                format: { value in value == 0 ? "off" : String(format: "%.4f", value) }
            )

            knobSlider(
                title: "Max pulse brightness",
                value: Binding(
                    get: { model.currentLevelProfile.maxPulseBrightness },
                    set: { newValue in model.updateCurrentLevelProfile { $0.maxPulseBrightness = newValue } }
                ),
                range: HoldProfileRange.maxPulseBrightness,
                format: { String(format: "%.3f", $0) }
            )

            knobSlider(
                title: "Startup boost",
                value: Binding(
                    get: { model.currentLevelProfile.startupBoostStrength },
                    set: { newValue in model.updateCurrentLevelProfile { $0.startupBoostStrength = newValue } }
                ),
                range: HoldProfileRange.startupBoostStrength,
                format: { String(format: "%.2f×", $0) }
            )

            knobSlider(
                title: "Startup duration (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.startupDurationMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.startupDurationMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.startupDurationMs),
                step: 50,
                format: { String(format: "%.0f", $0) }
            )

            Toggle(
                "Adaptive recovery",
                isOn: Binding(
                    get: { model.currentLevelProfile.adaptiveRecoveryEnabled },
                    set: { newValue in model.updateCurrentLevelProfile { $0.adaptiveRecoveryEnabled = newValue } }
                )
            )
        }
        .font(.caption)
    }

    /// A labelled slider keeps each knob's title, current value, and range visible in one row.
    private func knobSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value.wrappedValue))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let step {
                Slider(value: value, in: range, step: step)
            } else {
                Slider(value: value, in: range)
            }
        }
    }

    /// Bridges Int knobs onto the Double-based slider without leaking rounding details into the model.
    private func intBinding(
        get: @escaping () -> Int,
        set: @escaping (Int) -> Void
    ) -> Binding<Double> {
        Binding(
            get: { Double(get()) },
            set: { set(Int($0.rounded())) }
        )
    }

    /// Int32 knobs (CoreBrightness fade speed) need their own bridge since Swift will not implicitly narrow.
    private func int32Binding(
        get: @escaping () -> Int32,
        set: @escaping (Int32) -> Void
    ) -> Binding<Double> {
        Binding(
            get: { Double(get()) },
            set: { set(Int32($0.rounded())) }
        )
    }

    /// Slider expects Double ranges; the engine clamps with the matching integer ranges.
    private func doubleRange<T: BinaryInteger>(_ range: ClosedRange<T>) -> ClosedRange<Double> {
        Double(range.lowerBound)...Double(range.upperBound)
    }

    /// The slider maps onto named levels so the UI feels continuous without exposing misleading percentages.
    private var dimLevelBinding: Binding<Double> {
        Binding(
            get: {
                Double(SubMinimumLevel.allCases.firstIndex(of: model.preferences.dimLevel) ?? 3)
            },
            set: { value in
                let index = min(max(Int(value.rounded()), 0), SubMinimumLevel.allCases.count - 1)
                model.setDimLevel(SubMinimumLevel.allCases[index])
            }
        )
    }

    /// Menu diagnostics stay available only in advanced mode so normal users do not have to parse hardware state.
    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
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
