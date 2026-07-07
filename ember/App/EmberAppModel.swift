import AppKit
import Combine
import Foundation
import IOKit.hid
import ServiceManagement

/// App coordinator for persisted preferences, UI state, and serialized hardware control.
final class EmberAppModel: ObservableObject {
    @Published private(set) var preferences: EmberPreferences
    @Published private(set) var statusMessage = "Ready"
    @Published private(set) var diagnostics = KeyboardBacklightDiagnostics(
        coreBrightnessAvailable: false,
        iokitKeyboardBacklightAvailable: false,
        highPeriod: nil,
        lowPeriod: nil,
        enabled: nil,
        currentLevel: nil,
        isActive: false
    )

    private let store: PreferencesStore
    private let backend: KeyboardBrightnessBackend
    private let probe: KeyboardBacklightProbe
    private var isInSleepMode = false
    private lazy var automationMonitor = AutomationMonitor { [weak self] in
        self?.refreshDiagnostics()
        self?.restartEngineIfNeeded()
    }
    private lazy var engine = SubMinimumEngine(backend: backend, dutyProbe: KeyboardPWMDutyProbe())
    private lazy var shortcutController = KeyboardBrightnessShortcutController { [weak self] action in
        self?.handleKeyboardBrightnessShortcut(action)
    }

    init(
        store: PreferencesStore = PreferencesStore(),
        backend: KeyboardBrightnessBackend = CoreBrightnessBackend(),
        probe: KeyboardBacklightProbe = KeyboardBacklightProbe()
    ) {
        self.store = store
        self.backend = backend
        self.probe = probe
        self.preferences = store.load()
        if !store.hasSavedPreferences, let currentBrightness = try? backend.getBrightness() {
            preferences.brightnessPosition = UserBrightnessRange.sliderPosition(forRegularBrightness: currentBrightness)
        }

        installSystemObservers()
        automationMonitor.start(preferences: preferences.automation)
        applyLaunchAtLogin(preferences.launchAtLogin)
        refreshDiagnostics()
        restartEngineIfNeeded()
        applyKeyboardBrightnessShortcuts(preferences.keyboardBrightnessShortcutsEnabled)
    }

    /// Matches snapped slider ticks to labels, including the distinct hardware-off stop.
    func setBrightnessPosition(_ position: Double) {
        let snappedPosition = UserBrightnessRange.snappedSliderPosition(position)
        preferences.brightnessPosition = snappedPosition
        preferences.selectedPreset = KeyboardBrightnessPreset.sliderPreset(at: snappedPosition)
        saveAndApply()
    }

    /// Applies a labeled stop while preserving the preset label for menu display.
    func setPreset(_ preset: KeyboardBrightnessPreset) {
        preferences.selectedPreset = preset
        preferences.brightnessPosition = preset.brightnessPosition
        saveAndApply()
    }

    func setLaunchAtLogin(_ launchAtLogin: Bool) {
        preferences.launchAtLogin = launchAtLogin
        applyLaunchAtLogin(launchAtLogin)
        saveAndApply()
    }

    /// Preserves the legacy preference key while presenting battery saver as an automation gate.
    func setDisableOnBatterySaver(_ disabled: Bool) {
        preferences.pauseOnBatterySaver = disabled
        saveAndApply()
    }

    func setKeyboardBrightnessShortcutsEnabled(_ enabled: Bool) {
        preferences.keyboardBrightnessShortcutsEnabled = enabled
        if applyKeyboardBrightnessShortcuts(enabled) {
            store.save(preferences)
        } else {
            preferences.keyboardBrightnessShortcutsEnabled = false
            store.save(preferences)
        }
    }

    func setKeyboardBrightnessShortcutModifier(_ modifier: KeyboardBrightnessShortcutModifier) {
        preferences.keyboardBrightnessShortcutModifier = modifier
        if applyKeyboardBrightnessShortcuts(preferences.keyboardBrightnessShortcutsEnabled) {
            store.save(preferences)
        } else {
            preferences.keyboardBrightnessShortcutsEnabled = false
            store.save(preferences)
        }
    }

    /// Gates Ember when a separate keyboard is present.
    func setDisableOnExternalKeyboard(_ disabled: Bool) {
        preferences.automation.disableOnExternalKeyboard = disabled
        saveAndApply()
    }

    /// Gates Ember when an external display suggests a desk setup.
    func setDisableOnExternalDisplay(_ disabled: Bool) {
        preferences.automation.disableOnExternalDisplay = disabled
        saveAndApply()
    }

    /// Applies the configured sleep preset during macOS sleep notifications.
    func setEnableOnSleepMode(_ enabled: Bool) {
        preferences.automation.enableOnSleepMode = enabled
        saveAndApply()
    }

    /// Chooses the preset used by sleep-mode automation.
    func setSleepModePreset(_ preset: KeyboardBrightnessPreset) {
        preferences.automation.sleepModePreset = preset
        saveAndApply()
    }

    /// Applies the configured preset while local time is inside the stored window.
    func setEnableDuringTimeRange(_ enabled: Bool) {
        preferences.automation.enableDuringTimeRange = enabled
        saveAndApply()
    }

    /// Chooses the preset used by time-window automation.
    func setTimeRangePreset(_ preset: KeyboardBrightnessPreset) {
        preferences.automation.timeRangePreset = preset
        saveAndApply()
    }

    /// Updates the local start time without storing a date component.
    func setAutomationStartTime(_ time: EmberAutomationTime) {
        preferences.automation.startTime = time
        saveAndApply()
    }

    /// Updates the local end time without storing a date component.
    func setAutomationEndTime(_ time: EmberAutomationTime) {
        preferences.automation.endTime = time
        saveAndApply()
    }

    /// Refreshes hardware state; skips brightness reads during active fade cycles.
    func refreshDiagnostics() {
        automationMonitor.refreshSnapshot()
        let currentLevel = engine.isRunning ? nil : (try? backend.getBrightness())
        diagnostics = probe.diagnostics(currentLevel: currentLevel, isActive: engine.isRunning)
    }

    /// Automation diagnostics expose runtime state without duplicating Settings values.
    var automationDiagnosticFields: [KeyboardBacklightDiagnostics.Field] {
        let automation = preferences.automation
        let now = Date()
        let timeRangeActive = automation.enableDuringTimeRange && automation.contains(date: now)
        let nextBoundary = automation.nextTimeBoundary(after: now)
            .map { $0.formatted(date: .abbreviated, time: .shortened) }
            ?? "none"

        return [
            KeyboardBacklightDiagnostics.Field(
                label: "External keyboard detected",
                value: String(automationMonitor.hasExternalKeyboard)
            ),
            KeyboardBacklightDiagnostics.Field(
                label: "External display detected",
                value: String(automationMonitor.hasExternalDisplay)
            ),
            KeyboardBacklightDiagnostics.Field(
                label: "Sleep mode active",
                value: String(isInSleepMode)
            ),
            KeyboardBacklightDiagnostics.Field(
                label: "Time range active",
                value: String(timeRangeActive)
            ),
            KeyboardBacklightDiagnostics.Field(
                label: "Next time boundary",
                value: nextBoundary
            ),
            KeyboardBacklightDiagnostics.Field(
                label: "Automation disabled reason",
                value: automationDisabledReason ?? "none"
            ),
            KeyboardBacklightDiagnostics.Field(
                label: "Active automation override",
                value: automationPresetOverride?.title ?? "none"
            ),
        ]
    }

    func copyDiagnostics() {
        refreshDiagnostics()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullDiagnosticsReport, forType: .string)
        statusMessage = "Diagnostics copied"
    }

    func quit() {
        engine.stop()
        NSApplication.shared.terminate(nil)
    }

    private func saveAndApply() {
        store.save(preferences)
        automationMonitor.scheduleTimeBoundary(preferences: preferences.automation)
        restartEngineIfNeeded()
    }

    /// Applies transient runtime gates without mutating the user's chosen brightness.
    private func restartEngineIfNeeded() {
        guard !shouldDisableForBatterySaver else {
            engine.stop()
            statusMessage = "Disabled for Battery Saver"
            refreshDiagnostics()
            return
        }

        if let disabledReason = automationDisabledReason {
            engine.stop()
            statusMessage = disabledReason
            refreshDiagnostics()
            return
        }

        let presetOverride = automationPresetOverride
        if (presetOverride ?? preferences.selectedPreset)?.writesHardwareOff == true {
            applyHardwareOff()
        } else if UserBrightnessRange.isSubMinimum(effectiveBrightnessPosition) {
            applySubMinimumBrightness(position: effectiveBrightnessPosition)
        } else {
            applyRegularBrightness(position: effectiveBrightnessPosition)
        }
    }

    /// Starts or retargets the engine only for brightness below the hardware minimum.
    private func applySubMinimumBrightness(position sliderPosition: Double) {
        let position = UserBrightnessRange.subMinimumPosition(forSliderPosition: sliderPosition)

        if engine.start(profile: SubMinimumProfile(position: position)) {
            statusMessage = "Holding sub-minimum brightness"
            markDiagnosticsActive()
        } else {
            statusMessage = "CoreBrightness keyboard control unavailable"
            refreshDiagnostics()
        }
    }

    /// Releases Ember's fade loop before returning control to direct CoreBrightness writes.
    private func applyRegularBrightness(position sliderPosition: Double) {
        engine.stop()

        do {
            try backend.setBrightness(UserBrightnessRange.regularBrightness(forSliderPosition: sliderPosition))
            statusMessage = "Normal keyboard brightness"
        } catch {
            statusMessage = "CoreBrightness keyboard control unavailable"
        }

        refreshDiagnostics()
    }

    /// Off is a direct hardware state; running the sub-minimum engine would visibly pulse.
    private func applyHardwareOff() {
        engine.stop()

        do {
            try backend.setBrightness(0)
            statusMessage = "Keyboard brightness off"
        } catch {
            statusMessage = "CoreBrightness keyboard control unavailable"
        }

        refreshDiagnostics()
    }

    /// Marks diagnostics active without probing the CoreBrightness hot path mid-cycle.
    private func markDiagnosticsActive() {
        diagnostics = KeyboardBacklightDiagnostics(
            coreBrightnessAvailable: diagnostics.coreBrightnessAvailable,
            iokitKeyboardBacklightAvailable: diagnostics.iokitKeyboardBacklightAvailable,
            highPeriod: diagnostics.highPeriod,
            lowPeriod: diagnostics.lowPeriod,
            enabled: diagnostics.enabled,
            currentLevel: diagnostics.currentLevel,
            isActive: engine.isRunning
        )
    }

    private var shouldDisableForBatterySaver: Bool {
        preferences.pauseOnBatterySaver && ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Disable-style automations win before preset overrides to avoid fighting external setups.
    private var automationDisabledReason: String? {
        if preferences.automation.disableOnExternalKeyboard && automationMonitor.hasExternalKeyboard {
            return "Disabled for external keyboard"
        }

        if preferences.automation.disableOnExternalDisplay && automationMonitor.hasExternalDisplay {
            return "Disabled for external display"
        }

        return nil
    }

    /// Enable-style automations supply temporary preset targets without rewriting user choices.
    private var automationPresetOverride: KeyboardBrightnessPreset? {
        if preferences.automation.enableOnSleepMode && isInSleepMode {
            return preferences.automation.sleepModePreset
        }

        if preferences.automation.enableDuringTimeRange && preferences.automation.contains(date: Date()) {
            return preferences.automation.timeRangePreset
        }

        return nil
    }

    /// Active automation position, falling back to the user's stored slider position.
    private var effectiveBrightnessPosition: Double {
        automationPresetOverride?.brightnessPosition ?? preferences.brightnessPosition
    }

    /// Report mirrors the diagnostics panel to keep copied evidence complete.
    private var fullDiagnosticsReport: String {
        (diagnostics.fields + automationDiagnosticFields)
            .map { "\($0.label): \($0.value)" }
            .joined(separator: "\n")
    }

    /// Shortcut presses reuse the slider path so hardware writes and snapping stay consistent.
    private func handleKeyboardBrightnessShortcut(_ action: KeyboardBrightnessShortcutAction) {
        setBrightnessPosition(UserBrightnessRange.sliderPosition(
            afterStepping: preferences.brightnessPosition,
            action: action
        ))
    }

    /// Sleep, wake, and lock can restore keyboard brightness outside Ember.
    private func installSystemObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.isInSleepMode = true
            if self.preferences.automation.enableOnSleepMode {
                self.restartEngineIfNeeded()
            } else {
                self.engine.stop()
                self.statusMessage = "Paused for sleep"
            }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1_500))
                self?.isInSleepMode = false
                self?.refreshDiagnostics()
                self?.automationMonitor.scheduleTimeBoundary(preferences: self?.preferences.automation ?? .defaults)
                self?.restartEngineIfNeeded()
            }
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.engine.stop()
            self?.statusMessage = "Paused for lock screen"
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshDiagnostics()
            self?.restartEngineIfNeeded()
        }

        NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshDiagnostics()
            self?.restartEngineIfNeeded()
        }
    }

    /// Reports login-item failures while preserving the user's requested preference.
    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            statusMessage = "Launch at Login could not be updated"
        }
    }

    /// Event taps fail closed when macOS has not granted keyboard monitoring.
    @discardableResult
    private func applyKeyboardBrightnessShortcuts(_ enabled: Bool) -> Bool {
        let didApply = shortcutController.setEnabled(
            enabled,
            modifier: preferences.keyboardBrightnessShortcutModifier
        )
        if enabled && !didApply {
            statusMessage = "Keyboard shortcut needs Input Monitoring permission"
        }
        return didApply
    }
}

/// Event-driven automation state for hardware and wall-clock triggers.
private final class AutomationMonitor {
    private let onChange: @MainActor () -> Void
    private let hidManager: IOHIDManager
    private var timeTimer: Timer?
    private var currentPreferences = EmberAutomationPreferences.defaults
    private var didInstallDisplayCallback = false
    private(set) var hasExternalKeyboard = false
    private(set) var hasExternalDisplay = false

    /// Retains system callback registrations and funnels events back to the app model.
    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        hidManager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    deinit {
        timeTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        let context = Unmanaged.passUnretained(self).toOpaque()
        if didInstallDisplayCallback {
            CGDisplayRemoveReconfigurationCallback(automationDisplayChangedCallback, context)
        }
        IOHIDManagerUnscheduleFromRunLoop(
            hidManager,
            CFRunLoopGetMain(),
            CFRunLoopMode.defaultMode.rawValue
        )
        IOHIDManagerClose(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// Starts hardware callbacks and schedules the first time-range boundary.
    func start(preferences: EmberAutomationPreferences) {
        currentPreferences = preferences
        installKeyboardCallbacks()
        installDisplayCallback()
        installClockObservers()
        refreshHardwareState()
        scheduleTimeBoundary(preferences: preferences)
    }

    /// One-shot timer for the next start or end time; no periodic polling.
    func scheduleTimeBoundary(preferences: EmberAutomationPreferences) {
        currentPreferences = preferences
        timeTimer?.invalidate()
        timeTimer = nil

        guard let boundary = preferences.nextTimeBoundary(after: Date()) else {
            return
        }

        let interval = max(boundary.timeIntervalSinceNow, 1)
        timeTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.onChange()
                self.scheduleTimeBoundary(preferences: self.currentPreferences)
            }
        }
    }

    /// Recomputes cached state after system callbacks coalesce hardware changes.
    fileprivate func refreshSnapshot() {
        refreshHardwareState()
    }

    /// Recomputes cached state after system callbacks coalesce hardware changes.
    private func refreshHardwareState() {
        hasExternalKeyboard = detectExternalKeyboard()
        hasExternalDisplay = detectExternalDisplay()
    }

    /// Matching/removal callbacks avoid rediscovering HID devices on a fixed interval.
    private func installKeyboardCallbacks() {
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerSetDeviceMatching(hidManager, matching as CFDictionary)
        IOHIDManagerRegisterDeviceMatchingCallback(hidManager, automationKeyboardChangedCallback, context)
        IOHIDManagerRegisterDeviceRemovalCallback(hidManager, automationKeyboardChangedCallback, context)
        IOHIDManagerScheduleWithRunLoop(
            hidManager,
            CFRunLoopGetMain(),
            CFRunLoopMode.defaultMode.rawValue
        )
        IOHIDManagerOpen(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// CoreGraphics display callbacks report attach, detach, and topology changes directly.
    private func installDisplayCallback() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        if CGDisplayRegisterReconfigurationCallback(automationDisplayChangedCallback, context) == .success {
            didInstallDisplayCallback = true
        }
    }

    /// Clock changes can cross a boundary without any timer firing.
    private func installClockObservers() {
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSSystemClockDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAutomationChange()
            if let self {
                self.scheduleTimeBoundary(preferences: self.currentPreferences)
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAutomationChange()
            if let self {
                self.scheduleTimeBoundary(preferences: self.currentPreferences)
            }
        }
    }

    /// Cached-state update path shared by system callbacks.
    fileprivate func handleAutomationChange() {
        refreshHardwareState()
        onChange()
    }

    /// External display detection uses CoreGraphics because NSScreen does not expose built-in status.
    private func detectExternalDisplay() -> Bool {
        NSScreen.screens.contains { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }

            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) == 0
        }
    }

    /// HID transport is the stable signal that avoids treating the built-in keyboard as external.
    private func detectExternalKeyboard() -> Bool {
        guard let devices = IOHIDManagerCopyDevices(hidManager) as? Set<IOHIDDevice> else {
            return false
        }

        return devices.contains { device in
            guard let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String else {
                return false
            }

            return transport != "Built-In"
        }
    }

}

/// HID callback bridge; CoreFoundation owns the call stack, UI work returns to the main actor.
private let automationKeyboardChangedCallback: IOHIDDeviceCallback = { context, _, _, _ in
    guard let context else { return }
    let monitor = Unmanaged<AutomationMonitor>.fromOpaque(context).takeUnretainedValue()
    Task { @MainActor in
        monitor.handleAutomationChange()
    }
}

/// Display callback bridge for CoreGraphics reconfiguration events.
private let automationDisplayChangedCallback: CGDisplayReconfigurationCallBack = { _, _, context in
    guard let context else { return }
    let monitor = Unmanaged<AutomationMonitor>.fromOpaque(context).takeUnretainedValue()
    Task { @MainActor in
        monitor.handleAutomationChange()
    }
}
