import SwiftUI

struct SettingsView: View {
    private enum Category: String, CaseIterable, Identifiable {
        case brightness, automation, shortcuts, general

        var id: Self { self }
        var title: String { rawValue.capitalized }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .brightness: "sun.max"
            case .shortcuts: "command"
            case .automation: "clock"
            }
        }
    }

    let model: AppModel
    let updater: Updater
    @State private var category = Category.brightness
    @State private var isOnScreen = true

    var body: some View {
        // Native, so that it looks the way each macOS draws its sidebars.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(Category.allCases, selection: $category) { category in
                SidebarLabel(title: category.title, symbol: category.symbol, isSelected: self.category == category)
                    .listItemTint(.monochrome)
            }
            .scrollContentBackground(.hidden)
            .background(Color.ground)
            .navigationSplitViewColumnWidth(170)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ZStack {
                switch category {
                case .brightness: BrightnessSettings(model: model)
                case .automation: AutomationSettings(model: model)
                case .shortcuts: ShortcutSettings(model: model)
                case .general: GeneralSettings(model: model, updater: updater)
                }
            }
            // Pages animate only themselves in. A transition would keep one that is left early, over the next.
            .animation(nil, value: category)
            // Pages end below the title, which has no background of its own to cover them.
            .clipped()
            .padding(.top, 1)
            .background(Color.ground)
            .navigationTitle(category.title)
            // The ground shows through. The system's own shade depends on what is scrolled below, so it differs between
            // pages and flashes when they change.
            .toolbarBackground(.hidden, for: .windowToolbar)
        }
        .tint(.primary)
        .frame(width: 700, height: 500)
        .environment(\.isOnScreen, isOnScreen)
        .onScreenPresence { isOnScreen = $0 }
        // Only regular apps get menus at the top of the screen, so be one while the window is open.
        .onAppear {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }
}

/// Its symbol hops when it is chosen.
private struct SidebarLabel: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    @State private var selections = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).symbolEffect(.bounce.up, options: .speed(1.6), value: selections)
        }
        .onChange(of: isSelected) { if isSelected, !reduceMotion { selections += 1 } }
    }
}

/// A pane: cards on the window's ground.
private struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var hasAppeared = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], Metrics.pagePadding)
                .padding(.top, 8)
        }
        .opacity(hasAppeared ? 1 : 0)
        .offset(y: hasAppeared ? 0 : 8)
        .motion(value: hasAppeared)
        .onAppear { hasAppeared = true }
    }
}

/// Rows that belong together, with what they are above and what to know below.
private struct Card<Content: View, Footer: View>: View {
    var title: String?
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, Metrics.cardPadding)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content }
                .background(Color.card)
                // Also cuts off the line above the first row.
                .clipShape(.rect(cornerRadius: Metrics.cardRadius))
            footer
                .font(.system(size: 12))
                .foregroundStyle(.detail)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Metrics.cardPadding)
                .transition(.opacity)
        }
    }
}

private extension Card where Footer == EmptyView {
    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, content: content) {}
    }
}

private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    var symbol: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(.detail)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).contentTransition(.opacity)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.detail)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 8)
            control.labelsHidden()
        }
        .padding(.horizontal, Metrics.cardPadding)
        .padding(.vertical, 8)
        .frame(minHeight: 40)
        .overlay(alignment: .top) {
            Rectangle().fill(.hairline).frame(height: 1).padding(.leading, Metrics.cardPadding).offset(y: -1)
        }
        .transition(.opacity)
    }
}

private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title) { Switch(title: title, isOn: $isOn) }
    }
}

private struct Switch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(.ember)
    }
}

extension OpenSettingsAction {
    /// Menu bar apps are never frontmost by themselves.
    func inFront() {
        self()
        NSApp.activate(ignoringOtherApps: true)
    }
}

private extension View {
    /// Runs `action` when Ember comes to the front: the user may be back from System Settings.
    func onAppActivation(perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            action()
        }
    }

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

    private var version: String {
        if let version = updater.availableVersion { return "Ember \(version) is available" }
        return "Ember \(Bundle.main.version)"
    }

    var body: some View {
        Page {
            Card {
                SwitchRow(title: "Open at login", isOn: Binding(
                    get: { model.launchesAtLogin }, set: model.setLaunchesAtLogin
                ))
                SettingRow(title: "Menu bar icon") {
                    Picker("Menu bar icon", selection: Binding(
                        get: { model.settings.menuBarIcon }, set: model.setMenuBarIcon
                    )) {
                        ForEach(MenuBarIcon.allCases, id: \.self) { icon in
                            icon.image.help(icon.title).accessibilityLabel(icon.title).tag(icon)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(.segment)
                    .fixedSize()
                }
            }
            Card {
                SettingRow(title: version, detail: updater.isEnabled ? nil : "Only released versions can update.") {
                    Button(updater.availableVersion == nil ? "Check for Updates…" : "Update…", action: updater.check)
                        .disabled(!updater.isEnabled)
                }
                SwitchRow(title: "Check for updates automatically", isOn: Binding(
                    get: { updater.checksAutomatically }, set: updater.setChecksAutomatically
                ))
                .disabled(!updater.isEnabled)
                SettingRow(title: "Diagnostics", detail: "Technical details for a bug report.") {
                    Button(didCopy ? "Copied" : "Copy") {
                        model.copyDiagnostics()
                        didCopy = true
                    }
                }
            }
        }
        .motion(value: updater.availableVersion)
        .motion(value: didCopy)
        .onAppear(perform: model.refreshLaunchesAtLogin)
        .onAppActivation(perform: model.refreshLaunchesAtLogin)
        .task(id: didCopy) {
            guard didCopy, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            didCopy = false
        }
    }
}

// MARK: - Brightness

struct BrightnessSettings: View {
    let model: AppModel

    private static let timeouts: [Double] = [5, 10, 30, 60, 300]

    var body: some View {
        Page {
            if model.isSupported {
                Card {
                    BrightnessEditor(
                        model: model,
                        brightness: Binding(get: { model.settings.brightness }, set: model.setBrightness),
                        // Only when asked for: reading it here would redraw the card with every change of the light.
                        manualLevel: { model.level }
                    )
                } footer: {
                    // Only this cannot be seen from the controls themselves.
                    if let reason = model.scheduleReason {
                        Text("During \(reason), changes are temporary.")
                    }
                }
            }
            Card {
                SettingRow(
                    title: "Turn off when idle",
                    detail: model.settings.wakesOnlyForTyping
                        ? "Until you type."
                        : "Until you type or move the pointer."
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
                    SwitchRow(title: "Wake only when typing", isOn: Binding(
                        get: { model.settings.wakesOnlyForTyping }, set: model.setWakesOnlyForTyping
                    ))
                }
            }
        }
        .motion(value: model.settings)
        .motion(value: model.scheduleReason)
        .onAppear(perform: model.adoptSystemLevel)
    }
}

// MARK: - Shortcuts

struct ShortcutSettings: View {
    let model: AppModel

    var body: some View {
        let modifiers = model.settings.brightnessKeyModifiers
        let isLocked = !model.canUseBrightnessKeys
        Page {
            Card {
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
            Card(title: "Custom shortcuts") {
                ForEach(HotKeyAction.allCases) { action in
                    SettingRow(title: action.title) {
                        HotKeyRecorder(
                            hotKey: model.settings.hotKeys[action],
                            isRecording: isRecording(.action(action)),
                            onRecord: { model.setHotKey($0, for: action) }
                        )
                    }
                }
            } footer: {
                fineSteps((model.settings.hotKeys[.brighter] ?? model.settings.hotKeys[.dimmer])?.modifiers ?? [])
            }
        }
        .motion(value: model.settings)
        .motion(value: model.canUseBrightnessKeys)
        .onAppActivation(perform: model.applyHotKeys)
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
        Page {
            Card(title: "Dim automatically") {
                trigger(.hours) {
                    HStack(spacing: 6) {
                        DatePicker("From", selection: schedule.start.timeOfDay, displayedComponents: .hourAndMinute)
                        Text("to").foregroundStyle(.detail).fixedSize()
                        DatePicker("To", selection: schedule.end.timeOfDay, displayedComponents: .hourAndMinute)
                    }
                    .datePickerStyle(.field)
                    .padding(.trailing, 6)
                }
                trigger(.darkMode)
                if model.hasNightShift { trigger(.nightShift) }
                SettingRow(
                    title: "Sleep or another Focus",
                    detail: FocusFilter.isDimming ? "On now." : "In a Focus, add Ember under Focus Filters.",
                    symbol: "moon"
                ) {
                    Button("Focus Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")!)
                    }
                }
            }
            Card(title: "Brightness") {
                BrightnessEditor(model: model, brightness: schedule.brightness, manualLevel: { .standardDim })
            }
            Card(title: "Exceptions") {
                ForEach(Condition.allCases, id: \.self) { condition in
                    SettingRow(title: condition.title, symbol: condition.symbol) {
                        Picker(condition.title, selection: Binding(
                            get: { model.settings.reactions[condition] }, set: { model.setReaction($0, to: condition) }
                        )) {
                            Text("No change").tag(Reaction?.none)
                            Text("Pause dimming").tag(Reaction?.some(.pause))
                            Text("Turn keys off").tag(Reaction?.some(.turnOff))
                        }
                        .fixedSize()
                    }
                }
            }
        }
        .motion(value: model.settings)
    }

    /// - Parameter details: what there is to set about it, while it is on.
    private func trigger(
        _ trigger: Schedule.Trigger, @ViewBuilder details: () -> some View = { EmptyView() }
    ) -> some View {
        let isOn = model.settings.schedule.triggers.contains(trigger)
        let isEmpty = trigger == .hours && isOn && model.settings.schedule.start == model.settings.schedule.end
        return SettingRow(
            title: trigger.title, detail: isEmpty ? "Choose two different times." : nil, symbol: trigger.symbol
        ) {
            if isOn { details().transition(.opacity.combined(with: .offset(x: 8))) }
            Switch(title: trigger.title, isOn: Binding(get: { isOn }, set: { isOn in
                var schedule = model.settings.schedule
                if isOn { schedule.triggers.insert(trigger) } else { schedule.triggers.remove(trigger) }
                model.setSchedule(schedule)
            }))
        }
    }
}

// MARK: - Names and symbols

private extension Schedule.Trigger {
    var title: String {
        switch self {
        case .hours: "Set times"
        case .darkMode: "Dark Mode"
        case .nightShift: "Night Shift"
        }
    }

    var symbol: String {
        switch self {
        case .hours: "clock"
        case .darkMode: "circle.lefthalf.filled"
        case .nightShift: "sunset"
        }
    }
}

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
