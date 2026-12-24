import SwiftUI

/// Categories on the left, the chosen one's settings on the right.
struct SettingsView: View {
    private enum Category: String, CaseIterable, Identifiable {
        case general, shortcuts, automation

        var id: Self { self }
        var title: String { rawValue.capitalized }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .shortcuts: "command"
            case .automation: "clock"
            }
        }
    }

    let model: AppModel
    let updater: Updater
    @State private var category = Category.general

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(Category.allCases, selection: $category) { category in
                Label(category.title, systemImage: category.symbol)
            }
            .navigationSplitViewColumnWidth(170)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch category {
                case .general: GeneralSettings(model: model, updater: updater)
                case .shortcuts: ShortcutSettings(model: model)
                case .automation: AutomationSettings(model: model)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(category.title)
        }
        .tint(.ember)
        .frame(width: 640, height: 400)
        // Only regular apps get menus at the top of the screen, so be one while the window is open.
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }
}

/// A setting's name, an optional explanation and its control.
private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        // Not `LabeledContent`, which would pin the control to the first line of a two-line label.
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control.labelsHidden()
        }
    }
}

private extension View {
    /// Out of reach until a permission is granted. `disabled` alone neither fades custom controls nor stops
    /// them reacting to the pointer.
    func locked(_ isLocked: Bool) -> some View {
        disabled(isLocked).allowsHitTesting(!isLocked).opacity(isLocked ? 0.4 : 1)
    }
}

// MARK: - General

struct GeneralSettings: View {
    let model: AppModel
    let updater: Updater
    @State private var didCopy = false

    private static let timeouts: [Double] = [5, 10, 30, 60, 300]

    private var version: String {
        if let version = updater.availableVersion { return "Ember \(version) is available" }
        return "Ember \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")"
    }

    var body: some View {
        Form {
            Section {
                SettingRow(title: "Open at login") {
                    Toggle("Open at login", isOn: Binding(
                        get: { model.launchesAtLogin }, set: model.setLaunchesAtLogin
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                SettingRow(title: "Menu bar icon") {
                    TilePicker(
                        options: MenuBarIcon.allCases.map { .init(value: $0, name: $0.title, label: Text($0.image)) },
                        isSelected: { $0 == model.settings.menuBarIcon },
                        onTap: model.setMenuBarIcon
                    )
                }
            }
            Section {
                SettingRow(
                    title: "Turn off when idle",
                    detail: model.settings.wakesOnlyForTyping
                        ? "Dimmed keys go dark until you type."
                        : "Dimmed keys go dark until you type or move the pointer."
                ) {
                    Picker("Turn off when idle", selection: Binding(
                        get: { model.settings.idleTimeout }, set: model.setIdleTimeout
                    )) {
                        Text("Never").tag(Double?.none)
                        Divider()
                        ForEach(Self.timeouts, id: \.self) { seconds in
                            Text(Duration.seconds(seconds).formatted(.units(width: .wide))).tag(Double?.some(seconds))
                        }
                    }
                    .fixedSize()
                }
                if model.settings.idleTimeout != nil {
                    SettingRow(title: "Wake only when typing") {
                        Toggle("Wake only when typing", isOn: Binding(
                            get: { model.settings.wakesOnlyForTyping }, set: model.setWakesOnlyForTyping
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                }
            }
            Section {
                SettingRow(title: version, detail: updater.isEnabled ? nil : "Only released versions can update.") {
                    Button(updater.availableVersion == nil ? "Check for Updates…" : "Update…", action: updater.check)
                        .disabled(!updater.isEnabled)
                }
                SettingRow(title: "Check for updates automatically") {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updater.checksAutomatically }, set: updater.setChecksAutomatically
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!updater.isEnabled)
                }
                SettingRow(title: "Diagnostics", detail: "Technical details for a bug report.") {
                    Button(didCopy ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.diagnostics, forType: .string)
                        didCopy = true
                    }
                }
            }
        }
        .onAppear(perform: model.refreshLaunchesAtLogin)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLaunchesAtLogin()
        }
        .task(id: didCopy) {
            guard didCopy, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            didCopy = false
        }
    }
}

// MARK: - Shortcuts

struct ShortcutSettings: View {
    let model: AppModel

    var body: some View {
        let modifiers = model.settings.brightnessKeyModifiers
        let isLocked = !model.canUseBrightnessKeys
        Form {
            Section {
                if isLocked {
                    SettingRow(
                        title: "Allow Ember to use the brightness keys",
                        detail: "macOS calls this \(BrightnessKeyTap.permissionName). Ember only uses it for these keys."
                    ) {
                        Button("Allow…", action: model.requestBrightnessKeys)
                    }
                }
                SettingRow(title: "Brightness keys") {
                    HStack(spacing: 6) {
                        ModifierRecorder(
                            modifiers: modifiers,
                            isRecording: isRecording(.brightnessKeys),
                            onRecord: model.setBrightnessKeyModifiers
                        )
                        Image(systemName: "plus")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 3) {
                            KeyTile(systemImage: "sun.min")
                            KeyTile(systemImage: "sun.max")
                        }
                    }
                }
                .locked(isLocked)
            } footer: {
                fineSteps(modifiers).locked(isLocked)
            }
            Section {
                ForEach(HotKeyAction.allCases) { action in
                    SettingRow(title: action.title) {
                        HotKeyRecorder(
                            hotKey: model.settings.hotKeys[action],
                            isRecording: isRecording(.action(action)),
                            onRecord: { model.setHotKey($0, for: action) }
                        )
                    }
                }
            } header: {
                Text("Custom shortcuts")
            } footer: {
                fineSteps((model.settings.hotKeys[.brighter] ?? model.settings.hotKeys[.dimmer])?.modifiers ?? [])
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.applyHotKeys()
        }
    }

    private func isRecording(_ slot: AppModel.ShortcutSlot) -> Binding<Bool> {
        Binding(get: { model.recording == slot }, set: { model.setRecording($0, into: slot) })
    }

    @ViewBuilder
    private func fineSteps(_ modifiers: Set<ShortcutModifier>) -> some View {
        if !modifiers.isEmpty, let modifier = modifiers.fineModifier {
            HStack(spacing: 5) {
                Text("Hold")
                KeyTile(modifier.symbol)
                Text("for finer steps.")
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Automation

struct AutomationSettings: View {
    let model: AppModel

    private var schedule: Binding<Schedule> {
        Binding(get: { model.settings.schedule }, set: model.setSchedule)
    }

    var body: some View {
        Form {
            Section {
                SettingRow(
                    title: "Dim automatically",
                    detail: model.settings.schedule.trigger == .never
                        ? nil : "Your earlier brightness comes back afterwards."
                ) {
                    Picker("Dim automatically", selection: schedule.trigger) {
                        Text("Never").tag(Schedule.Trigger.never)
                        Text("At set times").tag(Schedule.Trigger.hours)
                        Text("In Dark Mode").tag(Schedule.Trigger.darkMode)
                    }
                    .fixedSize()
                }
                if model.settings.schedule.trigger == .hours {
                    SettingRow(title: "Hours") {
                        HStack(spacing: 6) {
                            DatePicker("From", selection: schedule.start.timeOfDay, displayedComponents: .hourAndMinute)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            DatePicker("To", selection: schedule.end.timeOfDay, displayedComponents: .hourAndMinute)
                        }
                    }
                }
                if model.settings.schedule.trigger != .never {
                    SettingRow(
                        title: "Brightness", detail: model.settings.schedule.level.name
                    ) {
                        LevelSlider(level: schedule.level, floorDuty: model.floorDuty)
                            .frame(width: 220)
                    }
                }
            }
            Section("Exceptions") {
                exception("Pause dimming", .pause)
                exception("Turn keys off", .turnOff)
            }
        }
    }

    /// A condition has one reaction at most, so choosing it here takes it away from the other row.
    private func exception(_ title: String, _ reaction: Reaction) -> some View {
        let chosen = Condition.allCases.filter { model.settings.reactions[$0] == reaction }
        return SettingRow(title: title, detail: chosen.isEmpty ? nil : Self.sentence(chosen)) {
            TilePicker(
                options: Condition.allCases.map {
                    .init(value: $0, name: $0.title, label: Text(Image(systemName: $0.symbol)))
                },
                isSelected: chosen.contains,
                onTap: { model.setReaction(chosen.contains($0) ? nil : reaction, to: $0) }
            )
        }
    }

    private static func sentence(_ conditions: [Condition]) -> String {
        let list = conditions.map(\.situation).formatted(.list(type: .or))
        return list.prefix(1).uppercased() + list.dropFirst()
    }
}

// MARK: - Names and symbols

extension Condition {
    var title: String {
        switch self {
        case .externalKeyboard: "External keyboard"
        case .externalDisplay: "External display"
        case .lowPowerMode: "Low Power Mode"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .externalKeyboard: "keyboard"
        case .externalDisplay: "display"
        case .lowPowerMode: "battery.25percent"
        }
    }

    fileprivate var situation: String {
        switch self {
        case .externalKeyboard, .externalDisplay: "with " + phrase
        case .lowPowerMode: "in " + phrase
        }
    }

    /// The title inside a sentence.
    var phrase: String {
        switch self {
        case .externalKeyboard: "an external keyboard"
        case .externalDisplay: "an external display"
        case .lowPowerMode: "Low Power Mode"
        }
    }
}

extension MenuBarIcon {
    var title: String { rawValue.capitalized }

    var symbol: String? {
        switch self {
        case .flame: nil
        case .sun: "sun.min.fill"
        case .keyboard: "keyboard.fill"
        }
    }

    fileprivate var image: Image {
        symbol.map(Image.init(systemName:)) ?? Image("MenuBarIcon").renderingMode(.template)
    }
}

private extension HotKeyAction {
    var title: String {
        switch self {
        case .toggle: "Turn dimming on or off"
        case .brighter: "Brighter"
        case .dimmer: "Dimmer"
        }
    }
}

private extension Binding<Int> {
    /// Bridges minutes after midnight to the `Date` a `DatePicker` edits.
    var timeOfDay: Binding<Date> {
        Binding<Date>(
            get: {
                Calendar.current.date(
                    bySettingHour: wrappedValue / 60, minute: wrappedValue % 60, second: 0, of: .now
                ) ?? .now
            },
            set: {
                let time = Calendar.current.dateComponents([.hour, .minute], from: $0)
                wrappedValue = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            }
        )
    }
}
