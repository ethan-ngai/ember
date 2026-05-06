import SwiftUI

/// Preferences owns the full control surface so menu interactions stay fast and predictable.
struct PreferencesView: View {
    @ObservedObject var model: EmberAppModel
    @State private var selectedSection: PreferencesSection? = .dimming
    @State private var isTimingExpanded = true
    @State private var isPulseExpanded = false
    @State private var isDiagnosticsExpanded = true

    var body: some View {
        NavigationSplitView {
            List(PreferencesSection.allCases, selection: $selectedSection) { section in
                Label(section.title, systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 170)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pageHeader
                    selectedPage
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(width: 700, height: 560)
        .onAppear {
            model.refreshDiagnostics()
        }
    }

    /// A stable title keeps sidebar navigation grounded as pages swap in the detail column.
    private var pageHeader: some View {
        Text((selectedSection ?? .dimming).title)
            .font(.title2.weight(.semibold))
    }

    /// Page routing keeps each settings area independent without spreading window layout across subviews.
    @ViewBuilder
    private var selectedPage: some View {
        switch selectedSection ?? .dimming {
        case .dimming:
            dimmingPage
        case .system:
            systemPage
        case .advanced:
            advancedPage
        }
    }

    /// Dimming uses a real dropdown here because presets should be selectable without menu-bar-only slider precision.
    private var dimmingPage: some View {
        VStack(alignment: .leading, spacing: 16) {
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
            .pickerStyle(.menu)
            .frame(width: 260, alignment: .leading)

            Slider(value: dimLevelBinding, in: 0...1)
                .frame(width: 320)

            Text(model.statusMessage)
                .foregroundStyle(.secondary)
        }
    }

    /// System settings are separated from brightness controls so background behavior is easier to scan.
    private var systemPage: some View {
        VStack(alignment: .leading, spacing: 16) {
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
    }

    /// Advanced controls stay behind the explicit toggle because these knobs can destabilize working defaults.
    private var advancedPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(
                "Advanced Tuning",
                isOn: Binding(
                    get: { model.preferences.advancedTuningEnabled },
                    set: model.setAdvancedTuningEnabled
                )
            )

            if model.preferences.advancedTuningEnabled {
                Picker(
                    "Editing Level",
                    selection: Binding(
                        get: { model.preferences.dimLevel },
                        set: model.setDimLevel
                    )
                ) {
                    ForEach(SubMinimumLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 260, alignment: .leading)

                DisclosureGroup("Timing", isExpanded: $isTimingExpanded) {
                    timingControls
                }

                DisclosureGroup("Pulse Shaping", isExpanded: $isPulseExpanded) {
                    pulseControls
                }

                DisclosureGroup("Hardware", isExpanded: $isDiagnosticsExpanded) {
                    diagnosticsControls
                }
            }
        }
    }

    /// Timing controls tune the animation windows without changing the preset list itself.
    private var timingControls: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.anchorBrightness = newValue } }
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
                title: "Jitter (ms)",
                value: intBinding(
                    get: { model.currentLevelProfile.jitterMs },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.jitterMs = newValue } }
                ),
                range: doubleRange(HoldProfileRange.jitterMs),
                step: 1,
                format: { String(format: "%.0f", $0) }
            )
        }
        .padding(.top, 8)
    }

    /// Pulse controls shape corrective writes separately from the core on/off animation cadence.
    private var pulseControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            knobSlider(
                title: "Reanchor strength",
                value: Binding(
                    get: { model.currentLevelProfile.reanchorStrength },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.reanchorStrength = newValue } }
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

            Picker(
                "Dimming curve",
                selection: Binding(
                    get: { model.currentLevelProfile.dimmingCurve },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.dimmingCurve = newValue } }
                )
            ) {
                ForEach(DimmingCurve.allCases) { curve in
                    Text(curve.displayName).tag(curve)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 300, alignment: .leading)

            Picker(
                "Pulse shape",
                selection: Binding(
                    get: { model.currentLevelProfile.microPulseShape },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.microPulseShape = newValue } }
                )
            ) {
                ForEach(MicroPulseShape.allCases) { shape in
                    Text(shape.displayName).tag(shape)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 300, alignment: .leading)

            knobSlider(
                title: "Target avg brightness",
                value: Binding(
                    get: { model.currentLevelProfile.targetAverageBrightness },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.targetAverageBrightness = newValue } }
                ),
                range: HoldProfileRange.targetAverageBrightness,
                format: { value in value == 0 ? "off" : String(format: "%.4f", value) }
            )

            knobSlider(
                title: "Max pulse brightness",
                value: Binding(
                    get: { model.currentLevelProfile.maxPulseBrightness },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.maxPulseBrightness = newValue } }
                ),
                range: HoldProfileRange.maxPulseBrightness,
                format: { String(format: "%.3f", $0) }
            )

            knobSlider(
                title: "Startup boost",
                value: Binding(
                    get: { model.currentLevelProfile.startupBoostStrength },
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.startupBoostStrength = newValue } }
                ),
                range: HoldProfileRange.startupBoostStrength,
                format: { String(format: "%.2fx", $0) }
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
                    set: { newValue in model.updateCurrentLevelProfile { profile in profile.adaptiveRecoveryEnabled = newValue } }
                )
            )
        }
        .padding(.top, 8)
    }

    /// Diagnostic rows are copy-oriented and intentionally mirror the raw report fields.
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
        .padding(.top, 8)
    }

    /// A labelled slider keeps each knob's value visible while preserving the engine's typed ranges.
    private func knobSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil,
        format: @escaping (Double) -> String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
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
        .frame(maxWidth: 460)
    }

    /// Fixed labels make hardware snapshots easy to compare after a refresh.
    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: 460)
    }

    /// Bridges Int-valued knobs onto Double sliders while keeping rounding localized to the view.
    private func intBinding(
        get: @escaping () -> Int,
        set: @escaping (Int) -> Void
    ) -> Binding<Double> {
        Binding(
            get: { Double(get()) },
            set: { set(Int($0.rounded())) }
        )
    }

    /// CoreBrightness fade speed is Int32, so it needs an explicit narrowing bridge from Slider.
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

    /// The settings slider mirrors the menu's continuous timing interpolation.
    private var dimLevelBinding: Binding<Double> {
        Binding(
            get: { model.preferences.dimLevelPosition },
            set: model.setDimLevelPosition
        )
    }
}

/// Sidebar destinations keep settings pages small enough for each control group to own its layout.
private enum PreferencesSection: String, CaseIterable, Identifiable {
    case dimming
    case system
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dimming:
            "Dimming"
        case .system:
            "System"
        case .advanced:
            "Advanced"
        }
    }

    var systemImage: String {
        switch self {
        case .dimming:
            "keyboard"
        case .system:
            "gearshape"
        case .advanced:
            "slider.horizontal.3"
        }
    }
}
