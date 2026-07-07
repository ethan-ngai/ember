import SwiftUI

/// Settings window content.
struct PreferencesView: View {
    @ObservedObject var model: EmberAppModel
    @State private var selectedSection: PreferencesSection? = .dimming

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
        .frame(width: 640, height: 420)
        .onAppear {
            model.refreshDiagnostics()
        }
    }

    private var pageHeader: some View {
        Text((selectedSection ?? .dimming).title)
            .font(.title2.weight(.semibold))
    }

    @ViewBuilder
    private var selectedPage: some View {
        switch selectedSection ?? .dimming {
        case .dimming:
            dimmingPage
        case .system:
            systemPage
        case .diagnostics:
            diagnosticsPage
        }
    }

    private var dimmingPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Preset", selection: presetSelectionBinding) {
                Label("Custom", systemImage: "slider.horizontal.3")
                    .tag(PresetSelection.custom)

                ForEach(KeyboardBrightnessPreset.allCases) { preset in
                    Label(preset.title, systemImage: preset.systemImage)
                        .tag(PresetSelection.preset(preset))
                }
            }
            .pickerStyle(.menu)
            .frame(width: 320)

            HStack {
                Text("Keyboard Brightness")
                Spacer()
                rangeLabel
            }
            .frame(width: 320)

            BrightnessSlider(value: brightnessBinding)
                .frame(width: 320)

            Text(model.statusMessage)
                .foregroundStyle(.secondary)
        }
    }

    private var systemPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsSection("General") {
                Toggle(
                    "Launch at Login",
                    isOn: Binding(
                        get: { model.preferences.launchAtLogin },
                        set: model.setLaunchAtLogin
                    )
                )

                HStack(spacing: 8) {
                    Toggle(
                        "Enable shortcut - ",
                        isOn: Binding(
                            get: { model.preferences.keyboardBrightnessShortcutsEnabled },
                            set: model.setKeyboardBrightnessShortcutsEnabled
                        )
                    )

                    Picker("", selection: shortcutModifierBinding) {
                        ForEach(KeyboardBrightnessShortcutModifier.allCases) { modifier in
                            Label(modifier.title, systemImage: modifier.systemImage)
                                .tag(modifier)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 105)
                    .disabled(!model.preferences.keyboardBrightnessShortcutsEnabled)

                    Text("+")
                        .foregroundStyle(.secondary)

                    Image(systemName: "sun.min")
                        .imageScale(.medium)
                        .help("Brightness Down")

                    Text("/")
                        .foregroundStyle(.secondary)

                    Image(systemName: "sun.max")
                        .imageScale(.medium)
                        .help("Brightness Up")
                }
                .help("The selected modifier plus the screen brightness keys controls keyboard brightness.")
            }

            settingsSection("Automation") {
                Toggle(
                    "Disable on Battery Saver",
                    isOn: Binding(
                        get: { model.preferences.pauseOnBatterySaver },
                        set: model.setDisableOnBatterySaver
                    )
                )

                Toggle(
                    "Disable on external keyboard",
                    isOn: Binding(
                        get: { model.preferences.automation.disableOnExternalKeyboard },
                        set: model.setDisableOnExternalKeyboard
                    )
                )

                Toggle(
                    "Disable on external monitor/display",
                    isOn: Binding(
                        get: { model.preferences.automation.disableOnExternalDisplay },
                        set: model.setDisableOnExternalDisplay
                    )
                )

                HStack(spacing: 8) {
                    Toggle(
                        "Enable",
                        isOn: Binding(
                            get: { model.preferences.automation.enableOnSleepMode },
                            set: model.setEnableOnSleepMode
                        )
                    )

                    presetPicker(selection: sleepModePresetBinding)
                        .disabled(!model.preferences.automation.enableOnSleepMode)

                    Text("on sleep mode")
                }

                HStack(spacing: 8) {
                    Toggle(
                        "Enable",
                        isOn: Binding(
                            get: { model.preferences.automation.enableDuringTimeRange },
                            set: model.setEnableDuringTimeRange
                        )
                    )

                    presetPicker(selection: timeRangePresetBinding)
                        .disabled(!model.preferences.automation.enableDuringTimeRange)

                    Text("from")

                    DatePicker(
                        "",
                        selection: automationStartDateBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .disabled(!model.preferences.automation.enableDuringTimeRange)

                    Text("to")
                        .foregroundStyle(.secondary)

                    DatePicker(
                        "",
                        selection: automationEndDateBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .disabled(!model.preferences.automation.enableDuringTimeRange)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    /// Mirrors the copyable diagnostics report.
    private var diagnosticsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.diagnostics.fields) { field in
                    diagnosticRow(field.label, field.value)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Automation")
                    .font(.headline)

                ForEach(model.automationDiagnosticFields) { field in
                    diagnosticRow(field.label, field.value)
                }
            }

            HStack {
                Button("Refresh diagnostics") {
                    model.refreshDiagnostics()
                }

                Button("Copy diagnostics") {
                    model.copyDiagnostics()
                }
            }
            .padding(.top, 8)
        }
    }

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

    private var rangeLabel: some View {
        Text(model.preferences.isSubMinimum ? "Sub-minimum" : "Normal")
            .font(.caption.weight(.medium))
            .foregroundStyle(model.preferences.isSubMinimum ? .orange : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { model.preferences.brightnessPosition },
            set: model.setBrightnessPosition
        )
    }

    private var presetSelectionBinding: Binding<PresetSelection> {
        Binding(
            get: {
                model.preferences.selectedPreset.map(PresetSelection.preset) ?? .custom
            },
            set: { selection in
                if case .preset(let preset) = selection {
                    model.setPreset(preset)
                }
            }
        )
    }

    private var shortcutModifierBinding: Binding<KeyboardBrightnessShortcutModifier> {
        Binding(
            get: { model.preferences.keyboardBrightnessShortcutModifier },
            set: model.setKeyboardBrightnessShortcutModifier
        )
    }

    private var sleepModePresetBinding: Binding<KeyboardBrightnessPreset> {
        Binding(
            get: { model.preferences.automation.sleepModePreset },
            set: model.setSleepModePreset
        )
    }

    private var timeRangePresetBinding: Binding<KeyboardBrightnessPreset> {
        Binding(
            get: { model.preferences.automation.timeRangePreset },
            set: model.setTimeRangePreset
        )
    }

    private var automationStartDateBinding: Binding<Date> {
        automationDateBinding(
            get: { model.preferences.automation.startTime },
            set: model.setAutomationStartTime
        )
    }

    private var automationEndDateBinding: Binding<Date> {
        automationDateBinding(
            get: { model.preferences.automation.endTime },
            set: model.setAutomationEndTime
        )
    }

    /// DatePicker needs Date, while persistence only needs local minutes since midnight.
    private func automationDateBinding(
        get: @escaping () -> EmberAutomationTime,
        set: @escaping (EmberAutomationTime) -> Void
    ) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: Date())
                    .addingTimeInterval(TimeInterval(get().minutesAfterMidnight * 60))
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                set(EmberAutomationTime(
                    hour: components.hour ?? 0,
                    minute: components.minute ?? 0
                ))
            }
        )
    }

    private func presetPicker(selection: Binding<KeyboardBrightnessPreset>) -> some View {
        Picker("Preset", selection: selection) {
            ForEach(KeyboardBrightnessPreset.allCases) { preset in
                Label(preset.title, systemImage: preset.systemImage)
                    .tag(preset)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 132)
    }

    private func settingsSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            content()
        }
        .frame(maxWidth: 460, alignment: .leading)
    }
}

/// Settings sidebar destinations.
private enum PreferencesSection: String, CaseIterable, Identifiable {
    case dimming
    case system
    case diagnostics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dimming:
            "Dimming"
        case .system:
            "System"
        case .diagnostics:
            "Diagnostics"
        }
    }

    var systemImage: String {
        switch self {
        case .dimming:
            "keyboard"
        case .system:
            "gearshape"
        case .diagnostics:
            "waveform.path.ecg"
        }
    }
}
