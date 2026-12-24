import AppKit
import Observation
import ServiceManagement

/// Decides which brightness the keyboard should have, and who holds it: Ember below the macOS minimum,
/// macOS everywhere else.
@Observable
final class AppModel {
    /// A place in Settings that a shortcut can be recorded into.
    enum ShortcutSlot: Hashable {
        case brightnessKeys
        case action(HotKeyAction)
    }

    private(set) var settings: EmberSettings
    /// The condition keeping Ember from its level right now, and what it does instead.
    private(set) var activeReaction: (condition: Condition, reaction: Reaction)?
    /// The shortcut being recorded.
    private(set) var recording: ShortcutSlot?
    /// The duty Ember is holding; nil while macOS is in charge.
    private(set) var heldDuty: Int?
    private(set) var floorDuty = 54
    private(set) var canUseBrightnessKeys = BrightnessKeyTap.isPermitted
    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    /// Why Ember cannot do anything on this Mac; nil when it can.
    let problem: BacklightProblem?
    @ObservationIgnored let history = History()
    @ObservationIgnored let backlight: KeyboardBacklight?
    @ObservationIgnored let store: SettingsStore
    @ObservationIgnored private var engine: DimmingEngine?
    @ObservationIgnored private var conditions: SystemConditions?
    @ObservationIgnored private var keyTap: BrightnessKeyTap?
    @ObservationIgnored private var hotKeys: HotKeyCenter?
    @ObservationIgnored private var permissionGuide: PermissionGuide?
    @ObservationIgnored private var idleMonitor: IdleMonitor?
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var isDisplayAsleep = false
    @ObservationIgnored private var scheduleTimer: Timer?
    @ObservationIgnored private var isHolding = false {
        didSet { updateIdleMonitor() }
    }
    /// Dark because of a `turnOff` reaction, whatever the level.
    @ObservationIgnored private var isForcedOff = false
    @ObservationIgnored private var savedSettings: EmberSettings?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    @ObservationIgnored private let readConditions: @MainActor () -> Set<Condition>
    @ObservationIgnored private let secondsSinceInput: @MainActor (IdleMonitor.Input) -> TimeInterval

    /// - Parameters:
    ///   - readConditions: replaced in tests, like `secondsSinceInput`.
    init(
        backlight: Result<any KeyboardBacklight, BacklightProblem>,
        store: SettingsStore,
        readConditions: @escaping @MainActor () -> Set<Condition> = SystemConditions.current,
        secondsSinceInput: @escaping @MainActor (IdleMonitor.Input) -> TimeInterval = IdleMonitor.systemSecondsSince
    ) {
        self.readConditions = readConditions
        self.secondsSinceInput = secondsSinceInput
        switch backlight {
        case .success(let found): (self.backlight, problem) = (found, nil)
        case .failure(let reason): (self.backlight, problem) = (nil, reason)
        }
        self.store = store
        savedSettings = store.load()
        settings = savedSettings ?? EmberSettings()
    }

    var isSupported: Bool { backlight != nil }
    var level: KeyboardLevel { settings.level }

    // MARK: - Lifecycle

    func start() {
        guard let backlight else { return history.add("Cannot control the backlight: \(problem, default: "–")") }
        history.add("Started")
        let knownFloor = store.loadFloorDuty()
        if let knownFloor { floorDuty = Int(knownFloor.rounded()) }
        engine = DimmingEngine(backlight: backlight, floorDuty: knownFloor) { [weak self] event in
            DispatchQueue.main.async { self?.handle(event) }
        }
        conditions = SystemConditions(read: readConditions) { [weak self] in
            self?.adoptLitSystemLevel()
            self?.apply()
        }
        keyTap = BrightnessKeyTap { [weak self] in self?.perform($0) }
        hotKeys = HotKeyCenter { [weak self] in self?.perform($0) }
        applyHotKeys()
        idleMonitor = IdleMonitor(secondsSince: secondsSinceInput) { [weak self] isIdle in
            self?.engine?.setDark(isIdle, because: .idle)
        }
        observeSystem()

        adoptLitSystemLevel()
        applySchedule()
        apply()
    }

    func stop() {
        saveNow()
        guard isHolding || isForcedOff else { return }
        engine?.releaseAndWait(to: isForcedOff ? systemTarget : settings.systemBrightness)
        isHolding = false
        isForcedOff = false
    }

    private func observeSystem() {
        // No notification comes for a display that is already asleep at launch.
        setDisplayAsleep(CGDisplayIsAsleep(CGMainDisplayID()) != 0)
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.applySchedule() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.setDisplayAsleep(true) }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                self?.setDisplayAsleep(false)
                self?.applySchedule()
            }
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applySchedule() }
            }
        }
    }

    private func setDisplayAsleep(_ isAsleep: Bool) {
        if isAsleep != isDisplayAsleep { history.add(isAsleep ? "Display went to sleep" : "Display woke up") }
        isDisplayAsleep = isAsleep
        engine?.setDark(isAsleep, because: .displayAsleep)
        updateIdleMonitor()
    }

    /// Watching for input costs a little, so do it only while there is light to turn off.
    private func updateIdleMonitor() {
        idleMonitor?.wakesOnlyForTyping = settings.wakesOnlyForTyping
        idleMonitor?.timeout = isHolding && !isDisplayAsleep ? settings.idleTimeout : nil
    }

    // MARK: - Brightness

    private func perform(_ binding: HotKeyBinding) {
        switch binding.action {
        case .toggle: setDimming(!level.isDim)
        case .brighter: setLevel(level.stepped(up: true, fine: binding.isFine))
        case .dimmer: setLevel(level.stepped(up: false, fine: binding.isFine))
        }
    }

    /// The user's choice, so idle keys light up to show it.
    func setLevel(_ level: KeyboardLevel) {
        idleMonitor?.wake()
        change(to: level)
    }

    private func change(to level: KeyboardLevel) {
        guard level != settings.level else { return }
        record(level)
        apply(isNewLevel: true)
    }

    private func record(_ level: KeyboardLevel) {
        if case .dim(let depth) = settings.level { settings.lastDepth = depth }
        settings.level = level
        if case .native(let brightness) = level { settings.systemBrightness = brightness }
        save()
    }

    /// Switches between the last dimmed level and the last macOS one.
    func setDimming(_ isOn: Bool) {
        guard isOn != level.isDim else { return }
        setLevel(isOn
            ? settings.lastDepth.map { .dim(depth: $0) } ?? .standardDim
            : .native(brightness: settings.systemBrightness))
    }

    /// Picks up brightness changes made outside Ember. Called when the panel opens.
    func adoptSystemLevel() {
        guard !level.isDim, !isForcedOff, let brightness = backlight?.brightness else { return }
        // Zero can also mean macOS dimmed an idle keyboard, so do not remember it as the user's choice.
        settings.level = brightness > 0 ? .native(brightness: brightness) : .off
        if brightness > 0 { settings.systemBrightness = brightness }
        save()
    }

    /// For when nobody asked: zero may just be an idle-dimmed keyboard, so it does not replace the saved level.
    private func adoptLitSystemLevel() {
        if let brightness = backlight?.brightness, brightness > 0 { adoptSystemLevel() }
    }

    /// What macOS should show when Ember is not holding.
    private var systemTarget: Double {
        level == .off ? 0 : settings.systemBrightness
    }

    /// Starts, updates or ends the hold to match the level and the conditions.
    private func apply(isNewLevel: Bool = false) {
        guard let engine, let conditions else { return }
        let met = Condition.allCases.compactMap { condition in
            settings.reactions[condition].flatMap { conditions.met.contains(condition) ? (condition, $0) : nil }
        }
        activeReaction = met.first { $0.1 == .turnOff } ?? met.first

        if activeReaction?.reaction == .turnOff, level != .off {
            guard !isForcedOff else { return }
            isForcedOff = true
            isHolding = false
            heldDuty = nil
            history.add("Turned the keys off: \(activeReaction?.condition.rawValue ?? "–")")
            engine.release(to: 0)
        } else if case .dim(let depth) = level, activeReaction == nil {
            isForcedOff = false
            isHolding = true
            engine.hold(depth: depth)
        } else if isHolding || isForcedOff || (isNewLevel && !level.isDim) {
            isForcedOff = false
            isHolding = false
            heldDuty = nil
            history.add("Released to macOS" + (activeReaction.map { ": \($0.condition.rawValue)" } ?? ""))
            engine.release(to: systemTarget)
        }
    }

    private func handle(_ event: DimmingEngine.Event) {
        switch event {
        case .measuredFloor(let duty):
            store.saveFloorDuty(duty)
            history.add(String(format: "Measured the macOS floor: %.2f", duty))
        case .holding(let duty, let floorDuty) where isHolding:
            // Not every step of the slider, just that a hold began.
            if heldDuty == nil { history.add("Holding duty \(duty)") }
            heldDuty = duty
            self.floorDuty = floorDuty
        case .overridden(let brightness) where isHolding:
            isHolding = false
            heldDuty = nil
            history.add(String(format: "Overridden from outside at %.4f", brightness))
            record(.native(brightness: brightness))
        case .holding, .overridden:
            // The hold ended while this was in flight.
            break
        }
    }

    // MARK: - Settings

    func setReaction(_ reaction: Reaction?, to condition: Condition) {
        settings.reactions[condition] = reaction
        save()
        apply()
    }

    func setMenuBarIcon(_ icon: MenuBarIcon) {
        settings.menuBarIcon = icon
        save()
    }

    func setIdleTimeout(_ timeout: Double?) {
        settings.idleTimeout = timeout
        save()
        updateIdleMonitor()
    }

    func setWakesOnlyForTyping(_ isOn: Bool) {
        settings.wakesOnlyForTyping = isOn
        save()
        updateIdleMonitor()
    }

    func setSchedule(_ schedule: Schedule) {
        let didChangeLevel = schedule.level != settings.schedule.level
        settings.schedule = schedule
        if didChangeLevel, settings.levelBeforeSchedule != nil { setLevel(schedule.level) }
        save()
        applySchedule()
    }

    func setHotKey(_ hotKey: HotKey?, for action: HotKeyAction) {
        // One combination cannot do two things; the newest use wins.
        if let hotKey {
            settings.hotKeys = settings.hotKeys.filter { !$0.value.isSameCombination(as: hotKey) }
        }
        settings.hotKeys[action] = hotKey
        save()
        recording = nil
        applyHotKeys()
    }

    func setBrightnessKeyModifiers(_ modifiers: Set<ShortcutModifier>) {
        settings.brightnessKeyModifiers = modifiers
        save()
        recording = nil
        applyHotKeys()
    }

    func setRecording(_ isRecording: Bool, into slot: ShortcutSlot) {
        guard isRecording != (recording == slot) else { return }
        recording = isRecording ? slot : nil
        applyHotKeys()
    }

    /// Also called when Ember comes to the front, in case the permission was just granted.
    func applyHotKeys() {
        canUseBrightnessKeys = BrightnessKeyTap.isPermitted
        // Lets go of the shortcuts while a new one is recorded, so that existing ones can be pressed too.
        let bindings = recording == nil ? HotKeyBinding.all(
            brightnessKeyModifiers: settings.brightnessKeyModifiers, hotKeys: settings.hotKeys
        ) : []
        hotKeys?.register(bindings.filter { !$0.hotKey.isBrightnessKey })
        keyTap?.bindings = bindings.filter(\.hotKey.isBrightnessKey)
        if case .action(let action) = recording {
            keyTap?.onRecord = { [weak self] in self?.setHotKey($0, for: action) }
        } else {
            keyTap?.onRecord = nil
        }
    }

    /// Opens System Settings and helps there until the brightness keys may be used.
    func requestBrightnessKeys() {
        let guide = permissionGuide ?? PermissionGuide { [weak self] in
            self?.applyHotKeys()
            NSApp.activate(ignoringOtherApps: true)
        }
        permissionGuide = guide
        guide.start()
    }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            history.add("Could not change the login item: \(error.localizedDescription)")
        }
        refreshLaunchesAtLogin()
        // Once switched off in System Settings, it can only be allowed again there.
        if enabled, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// The login item can also be changed in System Settings.
    func refreshLaunchesAtLogin() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Dragging the slider changes the settings up to 120 times a second; write them once it rests.
    private func save() {
        guard pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.saveNow()
        }
    }

    private func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        if settings != savedSettings {
            store.save(settings)
            savedSettings = settings
        }
    }

    // MARK: - Schedule

    /// When the hours in effect end; nil outside of them.
    var scheduleEnd: Date? {
        isScheduleActive ? settings.schedule.nextBoundary(after: .now) : nil
    }

    var isScheduleActive: Bool { settings.levelBeforeSchedule != nil }

    /// Acts only when the window begins or ends, so the level can still be changed by hand inside it.
    private func applySchedule() {
        let now = Date()
        let isDarkMode = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let isInside = settings.schedule.isActive(at: now, isDarkMode: isDarkMode)
        if isInside, settings.levelBeforeSchedule == nil {
            adoptLitSystemLevel()
            settings.levelBeforeSchedule = level
            change(to: settings.schedule.level)
        } else if !isInside, let previous = settings.levelBeforeSchedule {
            settings.levelBeforeSchedule = nil
            change(to: previous)
        }
        save()

        scheduleTimer?.invalidate()
        scheduleTimer = settings.schedule.nextBoundary(after: now).map { date in
            let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.applySchedule() }
            }
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }
}
