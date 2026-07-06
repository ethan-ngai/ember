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

    init(
        store: PreferencesStore = PreferencesStore(),
        backend: KeyboardBrightnessBackend = CoreBrightnessBackend(),
        probe: KeyboardBacklightProbe = KeyboardBacklightProbe()
    ) {
        self.store = store
        self.backend = backend
        self.probe = probe
        self.preferences = store.load()

        installSystemObservers()
        applyLaunchAtLogin(preferences.launchAtLogin)
        refreshDiagnostics()
        restartEngineIfNeeded()
    }

    func setEnabled(_ isEnabled: Bool) {
        preferences.isEnabled = isEnabled
        saveAndApply()
    }

    func setDimLevel(_ level: SubMinimumLevel) {
        setDimLevelPosition(level.position)
    }

    func setDimLevelPosition(_ position: Double) {
        preferences.dimLevelPosition = min(max(position, 0), 1)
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

    /// Applies transient runtime gates without mutating saved enablement.
    private func restartEngineIfNeeded() {
        guard preferences.isEnabled else {
            engine.stop()
            statusMessage = "Paused"
            refreshDiagnostics()
            return
        }

        guard !shouldPauseForBatterySaver else {
            engine.stop()
            statusMessage = "Paused for Battery Saver"
            refreshDiagnostics()
            return
        }

        if engine.start(profile: SubMinimumProfile(position: preferences.dimLevelPosition)) {
            statusMessage = "Holding \(preferences.dimLevel.displayName)"
            markDiagnosticsActive()
        } else {
            statusMessage = "CoreBrightness keyboard control unavailable"
            refreshDiagnostics()
        }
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
}
