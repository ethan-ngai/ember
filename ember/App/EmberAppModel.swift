import AppKit
import Combine
import Foundation
import ServiceManagement

/// App-level coordinator keeps SwiftUI views declarative while hardware control stays serialized.
final class EmberAppModel: ObservableObject {
    @Published private(set) var preferences: EmberPreferences
    @Published private(set) var statusMessage = "Ready"
    @Published private(set) var diagnostics = KeyboardBacklightDiagnostics(
        coreBrightnessAvailable: false,
        iokitKeyboardBacklightAvailable: false,
        highPeriod: nil,
        lowPeriod: nil,
        enabled: nil,
        activeBackend: "Unknown",
        currentLevel: nil,
        isActive: false
    )

    private let store: PreferencesStore
    private let controller: KeyboardBacklightController
    private let probe: KeyboardBacklightProbe
    private lazy var engine = SubMinimumEngine(controller: controller, dutyProbe: KeyboardPWMDutyProbe())

    /// Startup wires persisted state into the engine only after notification handlers are installed.
    init(
        store: PreferencesStore = PreferencesStore(),
        controller: KeyboardBacklightController = KeyboardBacklightController(),
        probe: KeyboardBacklightProbe = KeyboardBacklightProbe()
    ) {
        self.store = store
        self.controller = controller
        self.probe = probe
        // Hardware tuning is volatile enough that stale local profiles can hide whether the shipped timing actually works.
        var loadedPreferences = store.load()
        loadedPreferences.calibrationProfile = .legacyDefault
        self.preferences = loadedPreferences
        store.save(loadedPreferences)

        installSystemObservers()
        applyLaunchAtLogin(preferences.launchAtLogin)
        refreshDiagnostics()
        restartEngineIfNeeded()
    }

    /// The enable toggle is the main safety switch, so it starts or restores the CoreBrightness fade cycle.
    func setEnabled(_ isEnabled: Bool) {
        preferences.isEnabled = isEnabled
        saveAndApply()
    }

    /// Dim level changes restart the CoreBrightness fade cadence without using native key events.
    func setDimLevel(_ level: SubMinimumLevel) {
        preferences.dimLevel = level
        preferences.dimLevelPosition = EmberPreferences.position(for: level)
        saveAndApply()
    }

    /// Continuous level changes interpolate between preset anchors while keeping the nearest label readable.
    func setDimLevelPosition(_ position: Double) {
        let clamped = min(max(position, 0), 1)
        preferences.dimLevelPosition = clamped
        preferences.dimLevel = EmberPreferences.nearestLevel(for: clamped)
        saveAndApply()
    }

    /// Longer off windows make the result dimmer; shorter windows reduce visible flicker on sensitive hardware.
    func adjustCurrentLevelTiming(deltaMs: Int) {
        preferences.calibrationProfile.adjustCycle(for: preferences.dimLevel, deltaMs: deltaMs)
        saveAndApply()
    }

    /// Direct knob updates let the Preferences sliders adjust each fade-cycle parameter for the active level.
    func updateCurrentLevelProfile(_ transform: (inout HoldProfile) -> Void) {
        preferences.calibrationProfile.updateProfile(for: preferences.dimLevel, transform)
        saveAndApply()
    }

    /// Convenience accessor mirrors the live engine's knobs so the Preferences sliders bind directly.
    var currentLevelProfile: HoldProfile {
        preferences.calibrationProfile.profile(for: preferences.dimLevel)
    }

    /// Resetting the current level is a quick escape hatch while tuning the CoreBrightness fade window.
    func resetCurrentLevelTiming() {
        let defaults = CalibrationProfile.legacyDefault
        switch preferences.dimLevel {
        case .minimum:
            preferences.calibrationProfile.minimum = defaults.minimum
        case .ultraLow:
            preferences.calibrationProfile.ultraLow = defaults.ultraLow
        case .veryLow:
            preferences.calibrationProfile.veryLow = defaults.veryLow
        case .low:
            preferences.calibrationProfile.low = defaults.low
        case .mediumLow:
            preferences.calibrationProfile.mediumLow = defaults.mediumLow
        case .nearMinimum:
            preferences.calibrationProfile.nearMinimum = defaults.nearMinimum
        case .level7:
            preferences.calibrationProfile.level7 = defaults.level7
        case .level8:
            preferences.calibrationProfile.level8 = defaults.level8
        case .level9:
            preferences.calibrationProfile.level9 = defaults.level9
        case .level10:
            preferences.calibrationProfile.level10 = defaults.level10
        }
        saveAndApply()
    }

    /// Launch-at-login is stored locally and mirrored into macOS login item registration.
    func setLaunchAtLogin(_ launchAtLogin: Bool) {
        preferences.launchAtLogin = launchAtLogin
        applyLaunchAtLogin(launchAtLogin)
        saveAndApply()
    }

    /// Battery Saver pause is respected at runtime because low-power transitions can happen while the menu is closed.
    func setPauseOnBatterySaver(_ pause: Bool) {
        preferences.pauseOnBatterySaver = pause
        saveAndApply()
    }

    /// Advanced tuning stays opt-in so normal use is not dominated by hardware-debug controls.
    func setAdvancedTuningEnabled(_ enabled: Bool) {
        preferences.advancedTuningEnabled = enabled
        store.save(preferences)
    }

    /// Diagnostics are refreshed on demand because IOKit registry state can change after sleep, unlock, or hardware resets.
    /// Brightness is not read while the engine is strobing: the read serializes with the engine's writes
    /// and can delay an off fade into a visible flash, and a mid-strobe sample is meaningless anyway.
    func refreshDiagnostics() {
        let currentLevel = engine.isRunning ? nil : (try? controller.getBrightness())
        diagnostics = probe.diagnostics(
            activeBackend: controller.activeBackendName,
            currentLevel: currentLevel,
            isActive: engine.isRunning
        )

        if let totalPeriod = diagnostics.highPeriod.flatMap({ high in diagnostics.lowPeriod.map { high + $0 } }) {
            preferences.lastKnownPWMTotalPeriod = totalPeriod
            store.save(preferences)
        }
    }

    /// Copying the raw report keeps comparison with external diagnostics exact and avoids screenshots for debugging.
    func copyDiagnostics() {
        refreshDiagnostics()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics.report, forType: .string)
        statusMessage = "Diagnostics copied"
    }

    /// Quitting restores once before termination so the user is not left at Ember's dim target.
    func quit() {
        engine.stop()
        NSApplication.shared.terminate(nil)
    }

    /// Persisting and applying together prevents the UI from showing a state that the engine is not using.
    private func saveAndApply() {
        store.save(preferences)
        restartEngineIfNeeded()
    }

    /// Runtime gating keeps battery-saver pauses from racing the user's saved enabled state.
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

        let profile = preferences.calibrationProfile.fadeProfile(forPosition: preferences.dimLevelPosition)
        if engine.start(profile: profile) {
            preferences.lastSuccessfulStrategy = .coreBrightnessFadeLoop
            store.save(preferences)
            statusMessage = "Holding \(preferences.dimLevel.displayName) (\(profile.cycleIntervalMs) ms)"
            markDiagnosticsActive()
        } else {
            statusMessage = "CoreBrightness keyboard control unavailable"
            refreshDiagnostics()
        }
    }

    /// Active dimming owns the CoreBrightness hot path, so routine UI changes should not probe hardware mid-cycle.
    private func markDiagnosticsActive() {
        diagnostics = KeyboardBacklightDiagnostics(
            coreBrightnessAvailable: diagnostics.coreBrightnessAvailable,
            iokitKeyboardBacklightAvailable: diagnostics.iokitKeyboardBacklightAvailable,
            highPeriod: diagnostics.highPeriod,
            lowPeriod: diagnostics.lowPeriod,
            enabled: diagnostics.enabled,
            activeBackend: controller.activeBackendName,
            currentLevel: diagnostics.currentLevel,
            isActive: engine.isRunning
        )
    }

    /// Low Power Mode is checked dynamically because it can change without relaunching the app.
    private var shouldPauseForBatterySaver: Bool {
        preferences.pauseOnBatterySaver && ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// Sleep, wake, and lock transitions are treated as hardware resets because macOS may restore keyboard brightness itself.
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

    /// Login item failures are reported without rolling back preferences because macOS may require user approval.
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
