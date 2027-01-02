import SwiftUI

struct MenuPanel: View {
    let model: AppModel
    let updater: Updater
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    /// The level when the panel closed; nil while it is open. Showing this instead of the current one keeps the
    /// closed panel from redrawing with every change of a followed light.
    @State private var closedLevel: KeyboardLevel?

    private var level: KeyboardLevel { closedLevel ?? model.level }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.spacing) {
            header
            if model.isSupported {
                LevelSlider(level: Binding(get: { level }, set: model.setLevel), floorDuty: model.floorDuty)
            }
            if let version = updater.availableVersion {
                Button("Update to Ember \(version)…") {
                    dismiss()
                    updater.check()
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            }
        }
        .motion(value: updater.availableVersion)
        .padding(.horizontal, Metrics.panelPadding)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(width: Metrics.panelWidth)
        .onAppear(perform: model.adoptSystemLevel)
        .onScreenPresence { isOnScreen in
            // Opens at the current level instead of moving there.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { closedLevel = isOnScreen ? nil : model.level }
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            if model.isSupported {
                Group {
                    if let title = status.title {
                        Text(title).contentTransition(.opacity)
                    } else {
                        LevelLabel(level: level, floorDuty: model.floorDuty)
                    }
                }
                .transition(.opacity)
                .motion(value: status.title)
                .help(status.detail)
                .accessibilityValue(status.detail)
                Spacer(minLength: 0)
                SymbolButton(
                    title: model.isDimming ? "Turn off dimming" : "Turn on dimming",
                    image: Image("MenuBarIcon").renderingMode(.template),
                    color: model.isDimming ? .ember : nil,
                    action: model.toggleDimming
                )
                ForEach(LightSource.allCases, id: \.self, content: sourceButton)
            } else {
                Text(status.detail).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            SymbolButton(title: "Settings", image: Image(systemName: "gearshape")) {
                dismiss()
                openSettings.inFront()
            }
            .keyboardShortcut(",")
        }
        // The symbols line up with the slider, not the circles around them.
        .padding(.trailing, -6)
        // In the menu for a right click too, but ⌘Q is expected to work wherever there is a window.
        .background {
            Button("Quit Ember") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Follows the source, or stays at the level it had reached.
    private func sourceButton(_ source: LightSource) -> some View {
        let isOn = model.settings.brightness.source == source
        let isLocked = !isOn && model.light(of: source) == nil
        return SymbolButton(
            title: isLocked ? source.unavailable : isOn ? "Stop following \(source.phrase)" : "Follow \(source.phrase)",
            image: Image(systemName: source.symbol),
            isOn: isOn
        ) {
            model.setBrightness(isOn ? .fixed(model.level) : .following(source))
        }
        .disabled(isLocked)
        .opacity(isLocked ? 0.4 : 1)
        .motion(value: isLocked)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// What the keys do now, and why. Without a title, they are simply at the level.
    private var status: (title: String?, detail: String) {
        switch model.problem {
        case .noBacklitKeyboard: return ("Ember", "No backlit keyboard found")
        case .incompatibleSystem: return ("Ember", "Not compatible with this version of macOS")
        case nil: break
        }
        if let active = model.activeReaction {
            if active.reaction == .turnOff, model.settings.brightness != .fixed(.off) {
                return ("Off", "For " + active.condition.phrase)
            }
            if active.reaction == .pause, model.isDimming { return ("Paused", "For " + active.condition.phrase) }
        }
        if let end = model.scheduleEnd {
            return (nil, "Until \(end.formatted(date: .omitted, time: .shortened))")
        }
        if let reason = model.scheduleReason { return (nil, "During \(reason)") }
        if let source = model.settings.brightness.source { return (nil, "Following \(source.phrase)") }
        return (nil, "")
    }
}
