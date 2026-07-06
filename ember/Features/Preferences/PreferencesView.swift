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

    private var dimLevelBinding: Binding<Double> {
        Binding(
            get: { model.preferences.dimLevelPosition },
            set: model.setDimLevelPosition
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
