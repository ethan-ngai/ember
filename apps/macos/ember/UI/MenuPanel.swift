import SwiftUI

/// The menu bar popover.
struct MenuPanel: View {
    let model: AppModel
    let updater: Updater
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFlameHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.spacing) {
            header
            if model.isSupported {
                LevelSlider(level: Binding(get: { model.level }, set: model.setLevel), floorDuty: model.floorDuty)
            }
            if let version = updater.availableVersion {
                Button("Update to Ember \(version)…") {
                    dismiss()
                    updater.check()
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(Metrics.panelPadding)
        .frame(width: Metrics.panelWidth)
        .onAppear(perform: model.adoptSystemLevel)
    }

    private var header: some View {
        HStack(spacing: 8) {
            FlameButton(isOn: model.level.isDim) {
                withAnimation(reduceMotion ? nil : .level) { model.setDimming(!model.level.isDim) }
            }
            .onHover { isFlameHovered = $0 }
            .disabled(!model.isSupported)

            VStack(alignment: .leading, spacing: 1) {
                Text("Ember")
                    .font(.headline)
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            RoundButton(title: "Settings", symbol: "gearshape.fill") {
                dismiss()
                openSettings()
                // Menu bar apps are never frontmost by themselves.
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",")
            RoundButton(title: "Quit Ember", symbol: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    private var status: String {
        switch model.problem {
        case .noBacklitKeyboard: return "No backlit keyboard found"
        case .incompatibleSystem: return "Not compatible with this version of macOS"
        case nil: break
        }
        if isFlameHovered { return model.level.isDim ? "Turn off dimming" : "Turn on dimming" }
        if let active = model.activeReaction {
            if active.reaction == .turnOff, model.level != .off { return "Off for " + active.condition.phrase }
            if active.reaction == .pause, model.level.isDim { return "Paused for " + active.condition.phrase }
        }
        if let end = model.scheduleEnd {
            return "\(model.level.name) until \(end.formatted(date: .omitted, time: .shortened))"
        }
        return model.level.name
    }
}

/// Switches dimming.
private struct FlameButton: View {
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image("MenuBarIcon")
                .renderingMode(.template)
                .foregroundStyle(isOn ? .white : .detail)
                .frame(width: 34, height: 34)
                .background(isOn ? .ember : isHovered ? .hoveredTile : .tile, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityRepresentation {
            Toggle("Dimming", isOn: Binding(get: { isOn }, set: { _ in action() }))
        }
    }
}

private struct RoundButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.detail)
                .frame(width: 26, height: 26)
                .background(isHovered ? .hoveredTile : .tile, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}
