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
    }

    /// Mirrors the copyable diagnostics report.
    private var diagnosticsPage: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.diagnostics.fields) { field in
                diagnosticRow(field.label, field.value)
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

    private var shortcutModifierBinding: Binding<KeyboardBrightnessShortcutModifier> {
        Binding(
            get: { model.preferences.keyboardBrightnessShortcutModifier },
            set: model.setKeyboardBrightnessShortcutModifier
        )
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
