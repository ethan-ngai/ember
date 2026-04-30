import SwiftUI

/// Preferences mirrors the menu controls for users who prefer a persistent window while tuning direct dimming.
struct PreferencesView: View {
    @ObservedObject var model: EmberAppModel
    @State private var isCalibrationExpanded = false
    @State private var isDiagnosticsExpanded = false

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

                Toggle(
                    "Advanced Tuning",
                    isOn: Binding(
                        get: { model.preferences.advancedTuningEnabled },
                        set: model.setAdvancedTuningEnabled
                    )
                )
            }

            Section("Status") {
                Text(model.statusMessage)
                    .foregroundStyle(.secondary)
            }

            if model.preferences.advancedTuningEnabled {
                Section("Advanced") {
                    DisclosureGroup("Calibration - \(model.preferences.dimLevel.displayName)", isExpanded: $isCalibrationExpanded) {
                        calibrationControls
                    }

                    DisclosureGroup("Diagnostics", isExpanded: $isDiagnosticsExpanded) {
                        diagnosticsControls
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(width: 520, height: model.preferences.advancedTuningEnabled ? 760 : 420)
        .onAppear {
            model.refreshDiagnostics()
        }
    }

    /// Advanced calibration is collapsed by default because these sliders are hardware-specific escape hatches.
    private var calibrationControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Dimmer") {
                    model.adjustCurrentLevelTiming(deltaMs: 6)
                }

                Button("Smoother") {
                    model.adjustCurrentLevelTiming(deltaMs: -6)
                }

                Button("Reset Timing") {
                    model.resetCurrentLevelTiming()
                }
            }

            knobSlider(
                title: "Anchor brightness",
                value: Binding(
                    get: { model.currentLevelProfile.anchorBrightness },
                    set: { newValue in model.updateCurrentLevelProfile { $0.anchorBrightness = newValue } }
                ),
                range: HoldProfileRange.anchorBrightness,
                format: { String(format: "%.4f", $0) }
            )

            knobSlider(
                title: "Anchor hold (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.interruptDelayMs },
                    set: { newValue in model.updateCurrentLevelProfile { $0.interruptDelayMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.interruptDelayMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Cycle interval (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.correctionIntervalMs },
                    set: { newValue in model.updateCurrentLevelProfile { $0.correctionIntervalMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.correctionIntervalMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Fade speed",
                value: int32Binding(
                    get: { model.currentLevelProfile.fadeSpeed },
                    set: { newValue in model.updateCurrentLevelProfile { $0.fadeSpeed = newValue } }
                ),
                range: doubleRange(HoldProfileRange.fadeSpeed),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Timer leeway (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.timerLeewayMs },
                    set: { newValue in model.updateCurrentLevelProfile { $0.timerLeewayMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.timerLeewayMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Fade delay before reanchor (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.fadeDelayBeforeReanchorMs },
                    set: { newValue in model.updateCurrentLevelProfile { $0.fadeDelayBeforeReanchorMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.fadeDelayBeforeReanchorMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )

            knobSlider(
                title: "Jitter (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.jitterMs },
                    set: { newValue in model.updateCurrentLevelProfile { $0.jitterMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.jitterMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )
        }
    }

    /// Diagnostics are advanced-only because they are for hardware verification, not daily control.
    private var diagnosticsControls: some View {
        VStack(alignment: .leading, spacing: 8) {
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

    /// A labelled slider keeps each knob's title, current value, and range visible in one row.
    private func knobSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value.wrappedValue))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let step {
                Slider(value: value, in: range, step: step)
            } else {
                Slider(value: value, in: range)
            }
        }
    }

    /// Bridges Int-valued knobs onto the Double-based slider without leaking rounding details into the model.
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
}
