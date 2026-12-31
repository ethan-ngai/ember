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

    private enum Holder {
        case macOS, ember
        /// macOS, told to stay dark by a `turnOff` reaction, whatever the level.
        case forcedOff
    }

    private(set) var settings: EmberSettings {
        didSet { save() }
    }
    /// The condition keeping Ember from its level right now, and what it does instead.
    private(set) var activeReaction: (condition: Condition, reaction: Reaction)?
    private(set) var recording: ShortcutSlot?
    /// Not saved: it is out of date by the next launch.
    private var followed: FollowedLight?
    /// Shown on the keys for a moment while a stop of a curve is being set.
    @ObservationIgnored private var previewLevel: KeyboardLevel?
    /// Whether Ember is in charge of the keys rather than macOS.
    private(set) var isHolding = false
    /// The duty Ember is holding; nil at levels macOS can hold too.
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
    @ObservationIgnored private var lightFollower: LightFollower?
    @ObservationIgnored private var previewEnd: Task<Void, Never>?
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var isDisplayAsleep = false
    @ObservationIgnored private var scheduleTimer: Timer?
    @ObservationIgnored private var holder = Holder.macOS {
        didSet {
            if holder != .ember { heldDuty = nil }
            if isHolding != (holder == .ember) { isHolding.toggle() }
            updateMonitors()
        }
    }
    @ObservationIgnored private var savedSettings: EmberSettings?
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    @ObservationIgnored private let readConditions: @MainActor () -> Set<Condition>
    @ObservationIgnored private let secondsSinceInput: @MainActor (IdleMonitor.Input) -> TimeInterval
    @ObservationIgnored private let readLight: @MainActor (LightSource) -> Double?
    @ObservationIgnored private let nightShift: NightShift?
    @ObservationIgnored private let readNightShift: @MainActor () -> Bool

    var hasNightShift: Bool { nightShift != nil }

    /// Tests replace the closures.
    init(
        backlight: Result<any KeyboardBacklight, BacklightProblem>,
        store: SettingsStore,
        readConditions: @escaping @MainActor () -> Set<Condition> = SystemConditions.current,
        secondsSinceInput: @escaping @MainActor (IdleMonitor.Input) -> TimeInterval = IdleMonitor.systemSecondsSince,
        readLight: @escaping @MainActor (LightSource) -> Double? = { $0.read() },
        readNightShift: (@MainActor () -> Bool)? = nil
    ) {
        self.readLight = readLight
        let nightShift = readNightShift == nil ? NightShift() : nil
        self.nightShift = nightShift
        self.readNightShift = readNightShift ?? { nightShift?.isOn ?? false }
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

    /// Where the brightness is right now.
    var level: KeyboardLevel {
        switch settings.brightness {
        case .fixed(let level): level
        // Halfway until the source gives its first reading.
        case .following(let source):
            KeyboardLevel(sliderPosition: followed?.position ?? settings.curve(for: source).position(at: 0.5))
        }
    }

    /// Whether dimming is switched on, even if something pauses it or a followed light asks for bright keys.
    var isDimming: Bool { settings.brightness.dimming != nil }

    /// How much light a source has now, 0...1; nil if it cannot be followed.
    func light(of source: LightSource) -> Double? { readLight(source) }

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
        lightFollower = LightFollower(
            read: readLight,
            amount: { [weak self] in self?.followed?.amount },
            accept: { [weak self] in self?.accept($0) },
            glide: { [weak self] in self?.glide(by: $0) ?? false }
        )
        observeSystem()

        adoptLitSystemLevel()
        apply()
        Task {
            // Without knowing about the Focus, a schedule it started would end here and begin again.
            await FocusFilter.refresh()
            applySchedule()
        }
    }

    func stop() {
        saveNow()
        guard holder != .macOS else { return }
        engine?.releaseAndWait(to: holder == .forcedOff ? systemTarget : settings.systemBrightness)
        holder = .macOS
    }

    private func observeSystem() {
        // No notification comes for a display that is already asleep at launch.
        setDisplayAsleep(CGDisplayIsAsleep(CGMainDisplayID()) != 0)
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.applySchedule() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.observe(NSWorkspace.screensDidSleepNotification) { [weak self] in self?.setDisplayAsleep(true) }
        workspace.observe(NSWorkspace.screensDidWakeNotification) { [weak self] in
            self?.setDisplayAsleep(false)
            self?.applySchedule()
        }
        nightShift?.observe { [weak self] in self?.applySchedule() }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .focusFilterDidChange] {
            NotificationCenter.default.observe(name) { [weak self] in self?.applySchedule() }
        }
    }

    private func setDisplayAsleep(_ isAsleep: Bool) {
        if isAsleep != isDisplayAsleep { history.add(isAsleep ? "Display went to sleep" : "Display woke up") }
        if isDisplayAsleep, !isAsleep {
            // Wake up at the right level instead of gliding there from last night's.
            readFollowedLight()
            apply()
        }
        isDisplayAsleep = isAsleep
        engine?.setDark(isAsleep, because: .displayAsleep)
        updateMonitors()
    }

    /// Watching costs a little, so do it only while there is a level to change.
    private func updateMonitors() {
        let isLit = holder == .ember && !isDisplayAsleep
        idleMonitor?.wakesOnlyForTyping = settings.wakesOnlyForTyping
        idleMonitor?.timeout = isLit ? settings.idleTimeout : nil
        lightFollower?.source = isLit ? settings.brightness.source : nil
    }

    // MARK: - Brightness

    private func perform(_ binding: HotKeyBinding) {
        switch binding.action {
        case .toggle: toggleDimming()
        case .brighter: setLevel(level.stepped(up: true, fine: binding.isFine))
        case .dimmer: setLevel(level.stepped(up: false, fine: binding.isFine))
        }
    }

    /// Whatever was being followed no longer is.
    func setLevel(_ level: KeyboardLevel) { setBrightness(.fixed(level)) }

    /// The user's choice, so idle keys light up to show it.
    func setBrightness(_ brightness: Brightness) {
        idleMonitor?.wake()
        change(to: brightness)
    }

    private func change(to brightness: Brightness) {
        guard brightness != settings.brightness else { return }
        endPreview()
        record(brightness)
        apply(isNewLevel: true)
    }

    private func record(_ brightness: Brightness) {
        if let dimming = settings.brightness.dimming { settings.lastDimming = dimming }
        settings.brightness = brightness
        if case .fixed(.native(let system)) = brightness { settings.systemBrightness = system }
        followed = nil
        readFollowedLight()
    }

    /// Goes to the right level at once. Keeps the last one if there is no reading.
    private func readFollowedLight() {
        guard let source = settings.brightness.source, let amount = readLight(source) else { return }
        followed = FollowedLight(amount: amount, curve: settings.curve(for: source))
    }

    private func accept(_ amount: Double) {
        guard let source = settings.brightness.source else { return }
        if followed == nil { followed = FollowedLight(amount: amount, curve: settings.curve(for: source)) }
        followed?.amount = amount
    }

    private func glide(by step: Double) -> Bool {
        guard let source = settings.brightness.source else { return false }
        let hasMore = followed?.glide(along: settings.curve(for: source), by: step) ?? false
        apply()
        return hasMore
    }

    /// Shows the level being set on the keys, if Ember is holding them, whatever the light is now.
    func setCurve(_ level: KeyboardLevel, atStop stop: Int, for source: LightSource) {
        var curve = settings.curve(for: source)
        curve.set(level, atStop: stop)
        guard curve != settings.curve(for: source) else { return }
        settings.curves[source] = curve
        if settings.brightness.source == source, let amount = followed?.amount {
            followed = FollowedLight(amount: amount, curve: curve)
        }
        idleMonitor?.wake()
        previewLevel = level
        apply()
        // On a timer, not when the drag ends: that is never reported if the window closes first.
        previewEnd?.cancel()
        previewEnd = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            self?.endPreview()
            self?.apply()
        }
    }

    func resetCurve(for source: LightSource) {
        settings.curves[source] = nil
        endPreview()
        readFollowedLight()
        apply()
    }

    private func endPreview() {
        previewEnd?.cancel()
        previewEnd = nil
        previewLevel = nil
    }

    func toggleDimming() { setDimming(!isDimming) }

    /// Switches between the last way of dimming and the last macOS level.
    func setDimming(_ isOn: Bool) {
        guard isOn != isDimming else { return }
        setBrightness(isOn
            ? settings.lastDimming?.brightness ?? .fixed(.standardDim)
            : .fixed(.native(brightness: settings.systemBrightness)))
    }

    /// Picks up brightness changes made outside Ember. Called when the panel opens.
    func adoptSystemLevel() {
        guard !isDimming, holder != .forcedOff, let brightness = backlight?.brightness else { return }
        // Zero can also mean macOS dimmed an idle keyboard, so do not remember it as the user's choice.
        settings.brightness = .fixed(brightness > 0 ? .native(brightness: brightness) : .off)
        if brightness > 0 { settings.systemBrightness = brightness }
    }

    /// For when nobody asked: zero may just be an idle-dimmed keyboard, so it does not replace the saved level.
    private func adoptLitSystemLevel() {
        if let brightness = backlight?.brightness, brightness > 0 { adoptSystemLevel() }
    }

    /// What macOS should show when Ember is not holding.
    private var systemTarget: Double {
        settings.brightness == .fixed(.off) ? 0 : settings.systemBrightness
    }

    /// Starts, updates or ends the hold to match the level and the conditions.
    private func apply(isNewLevel: Bool = false) {
        guard let engine, let conditions else { return }
        // Nobody followed the light in the meantime.
        if holder != .ember { readFollowedLight() }
        let met = Condition.allCases.compactMap { condition in
            settings.reactions[condition].flatMap { conditions.met.contains(condition) ? (condition, $0) : nil }
        }
        activeReaction = met.first { $0.1 == .turnOff } ?? met.first

        if activeReaction?.reaction == .turnOff, settings.brightness != .fixed(.off) {
            guard holder != .forcedOff else { return }
            holder = .forcedOff
            history.add("Turned the keys off: \(activeReaction?.condition.rawValue ?? "–")")
            engine.release(to: 0)
        } else if isDimming, activeReaction == nil {
            holder = .ember
            engine.hold(previewLevel ?? level)
        } else if holder != .macOS || (isNewLevel && !isDimming) {
            holder = .macOS
            history.add("Released to macOS" + (activeReaction.map { ": \($0.condition.rawValue)" } ?? ""))
            engine.release(to: systemTarget)
        }
    }

    private func handle(_ event: DimmingEngine.Event) {
        switch event {
        case .measuredFloor(let duty):
            store.saveFloorDuty(duty)
            floorDuty = Int(duty.rounded())
            history.add(String(format: "Measured the macOS floor: %.2f", duty))
        case .holding(let duty) where holder == .ember:
            // Not every step of the slider, just that a hold began.
            if heldDuty == nil, let duty { history.add("Holding duty \(duty)") }
            heldDuty = duty
        case .overridden(let brightness) where holder == .ember:
            holder = .macOS
            history.add(String(format: "Overridden from outside at %.4f", brightness))
            endPreview()
            record(.fixed(.native(brightness: brightness)))
        case .holding, .overridden:
            // The hold ended while this was in flight.
            break
        }
    }

    // MARK: - Settings

    func setReaction(_ reaction: Reaction?, to condition: Condition) {
        settings.reactions[condition] = reaction
        apply()
    }

    func setMenuBarIcon(_ icon: MenuBarIcon) {
        settings.menuBarIcon = icon
    }

    func setIdleTimeout(_ timeout: Double?) {
        settings.idleTimeout = timeout
        updateMonitors()
    }

    func setWakesOnlyForTyping(_ isOn: Bool) {
        settings.wakesOnlyForTyping = isOn
        updateMonitors()
    }

    func setSchedule(_ schedule: Schedule) {
        let isNewBrightness = schedule.brightness != settings.schedule.brightness
        settings.schedule = schedule
        if isNewBrightness, isScheduleActive { setBrightness(schedule.brightness) }
        applySchedule()
    }

    func setHotKey(_ hotKey: HotKey?, for action: HotKeyAction) {
        // One combination cannot do two things; the newest use wins.
        if let hotKey {
            settings.hotKeys = settings.hotKeys.filter { !$0.value.isSameCombination(as: hotKey) }
        }
        settings.hotKeys[action] = hotKey
        recording = nil
        applyHotKeys()
    }

    func setBrightnessKeyModifiers(_ modifiers: Set<ShortcutModifier>) {
        settings.brightnessKeyModifiers = modifiers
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

    /// When the schedule ends; nil outside of it, or if something other than the clock keeps it going.
    var scheduleEnd: Date? {
        guard isScheduleActive, !FocusFilter.isDimming, activeTriggers(at: .now) == [.hours] else { return nil }
        return settings.schedule.nextBoundary(after: .now)
    }

    /// What dims automatically now, as a phrase; nil outside of the schedule.
    var scheduleReason: String? {
        guard isScheduleActive else { return nil }
        if FocusFilter.isDimming { return "this Focus" }
        let active = activeTriggers(at: .now)
        return active.contains(.nightShift) ? "Night Shift" : active.contains(.darkMode) ? "Dark Mode" : "set times"
    }

    var isScheduleActive: Bool { settings.brightnessBeforeSchedule != nil }

    /// Acts only when the window begins or ends, so the level can still be changed by hand inside it.
    private func applySchedule() {
        let now = Date()
        let isInside = FocusFilter.isDimming || !activeTriggers(at: now).isEmpty
        if isInside, settings.brightnessBeforeSchedule == nil {
            adoptLitSystemLevel()
            settings.brightnessBeforeSchedule = settings.brightness
            change(to: settings.schedule.brightness)
        } else if !isInside, let previous = settings.brightnessBeforeSchedule {
            settings.brightnessBeforeSchedule = nil
            change(to: previous)
        }

        scheduleTimer?.invalidate()
        scheduleTimer = settings.schedule.nextBoundary(after: now).map { date in
            Timer.onMain(at: date) { [weak self] in self?.applySchedule() }
        }
    }

    private func activeTriggers(at date: Date) -> Set<Schedule.Trigger> {
        settings.schedule.active(
            at: date,
            isDarkMode: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
            isNightShiftOn: readNightShift()
        )
    }
}
