import AppKit
import Combine
import Foundation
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
        applyLaunchAtLogin(preferences.launchAtLogin)
        refreshDiagnostics()
        restartEngineIfNeeded()
        applyKeyboardBrightnessShortcuts(preferences.keyboardBrightnessShortcutsEnabled)
    }

    func setBrightnessPosition(_ position: Double) {
        preferences.brightnessPosition = UserBrightnessRange.snappedSliderPosition(position)
        saveAndApply()
    }

    func setLaunchAtLogin(_ launchAtLogin: Bool) {
        preferences.launchAtLogin = launchAtLogin
        applyLaunchAtLogin(launchAtLogin)
        saveAndApply()
    }

    func setPauseOnBatterySaver(_ pause: Bool) {
        preferences.pauseOnBatterySaver = pause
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

    /// Refreshes hardware state; skips brightness reads during active fade cycles.
    func refreshDiagnostics() {
        let currentLevel = engine.isRunning ? nil : (try? backend.getBrightness())
        diagnostics = probe.diagnostics(currentLevel: currentLevel, isActive: engine.isRunning)
    }

    func copyDiagnostics() {
        refreshDiagnostics()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics.report, forType: .string)
        statusMessage = "Diagnostics copied"
    }

    func quit() {
        engine.stop()
        NSApplication.shared.terminate(nil)
    }

    private func saveAndApply() {
        store.save(preferences)
        restartEngineIfNeeded()
    }

    /// Applies transient runtime gates without mutating the user's chosen brightness.
    private func restartEngineIfNeeded() {
        guard !shouldPauseForBatterySaver else {
            engine.stop()
            statusMessage = "Paused for Battery Saver"
            refreshDiagnostics()
            return
        }

        if preferences.isSubMinimum {
            applySubMinimumBrightness()
        } else {
            applyRegularBrightness()
        }
    }

    /// Starts or retargets the engine only for brightness below the hardware minimum.
    private func applySubMinimumBrightness() {
        let position = UserBrightnessRange.subMinimumPosition(forSliderPosition: preferences.brightnessPosition)

        if engine.start(profile: SubMinimumProfile(position: position)) {
            statusMessage = "Holding sub-minimum brightness"
            markDiagnosticsActive()
        } else {
            statusMessage = "CoreBrightness keyboard control unavailable"
            refreshDiagnostics()
        }
    }

    /// Releases Ember's fade loop before returning control to direct CoreBrightness writes.
    private func applyRegularBrightness() {
        engine.stop()

        do {
            try backend.setBrightness(UserBrightnessRange.regularBrightness(forSliderPosition: preferences.brightnessPosition))
            statusMessage = "Normal keyboard brightness"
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

    private var shouldPauseForBatterySaver: Bool {
        preferences.pauseOnBatterySaver && ProcessInfo.processInfo.isLowPowerModeEnabled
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
            self?.engine.stop()
            self?.statusMessage = "Paused for sleep"
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1_500))
                self?.refreshDiagnostics()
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
