import SwiftUI

/// Preferences mirrors the menu controls for users who prefer a persistent window while tuning direct dimming.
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

            }

            Section("Calibration — \(model.preferences.dimLevel.displayName)") {
                Text("""
                    Tuning order: pick the lowest stable anchor brightness, keep anchor hold short, then \
                    use Fade delay before reanchor as the main brightness knob (longer = dimmer). Use \
                    Reanchor strength and Correction count/spacing to smooth the pulse. Use Cycle interval \
                    only for stability. Add Jitter to break visible rhythm.
                    """)
                    .font(.caption)
                    .foregroundStyle(.secondary)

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
                    title: "Fade delay before reanchor (ms)",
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

                Picker(
                    "Dimming curve",
                    selection: Binding(
                        get: { model.currentLevelProfile.dimmingCurve },
                        set: { newValue in model.updateCurrentLevelProfile { $0.dimmingCurve = newValue } }
                    )
                ) {
                    ForEach(DimmingCurve.allCases) { curve in
                        Text(curve.displayName).tag(curve)
                    }
                }

                Picker(
                    "Pulse shape",
                    selection: Binding(
                        get: { model.currentLevelProfile.microPulseShape },
                        set: { newValue in model.updateCurrentLevelProfile { $0.microPulseShape = newValue } }
                    )
                ) {
                    ForEach(MicroPulseShape.allCases) { shape in
                        Text(shape.displayName).tag(shape)
                    }
                }

                knobSlider(
                    title: "Target average brightness",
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
                    title: "Startup boost strength",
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
        .frame(width: 520, height: 1180)
        .onAppear {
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
