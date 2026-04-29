import AppKit
import Combine
import Foundation
import ServiceManagement

/// App-level coordinator keeps SwiftUI views declarative while hardware control stays serialized.
final class EmberAppModel: ObservableObject {
    @Published private(set) var preferences: EmberPreferences
    @Published private(set) var statusMessage = "Ready"
    @Published private(set) var accessibilityTrusted = AccessibilityPermissionChecker.isTrusted(prompt: false)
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
    private let calibrator: FadeTimingCalibrator
    private lazy var engine = SubMinimumEngine(controller: controller) { [weak self] in
        self?.preferences.calibrationProfile ?? .fallback
    }

    /// Startup wires persisted state into the engine only after notification handlers are installed.
    init(
        store: PreferencesStore = PreferencesStore(),
        controller: KeyboardBacklightController = KeyboardBacklightController(),
        probe: KeyboardBacklightProbe = KeyboardBacklightProbe()
    ) {
        self.store = store
        self.controller = controller
        self.probe = probe
        self.calibrator = FadeTimingCalibrator(controller: controller)
        self.preferences = store.load()

        installSystemObservers()
        applyLaunchAtLogin(preferences.launchAtLogin)
        refreshDiagnostics()
        restartEngineIfNeeded()
    }

    /// The enable toggle is the main safety switch, so it immediately starts or stops the hardware loop.
    func setEnabled(_ isEnabled: Bool) {
        preferences.isEnabled = isEnabled
        saveAndApply()
    }

    /// Dim level changes restart the loop so the next cycle uses a coherent timing profile.
    func setDimLevel(_ level: SubMinimumLevel) {
        preferences.dimLevel = level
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

    /// Permission prompting is explicit to avoid surprising the user during passive menu rendering.
    func requestAccessibilityPermission() {
        accessibilityTrusted = AccessibilityPermissionChecker.isTrusted(prompt: true)
        statusMessage = accessibilityTrusted ? "Accessibility permission granted" : "Waiting for Accessibility permission"
    }

    /// Calibration updates stored timing and restarts only if below-minimum mode is currently enabled.
    func recalibrate() {
        engine.recalibrate()

        do {
            preferences.calibrationProfile = try calibrator.calibrate()
            store.save(preferences)
            statusMessage = "Calibration updated"
            restartEngineIfNeeded()
        } catch {
            statusMessage = error.localizedDescription
            restartEngineIfNeeded()
        }
    }

    /// Status refresh is cheap and keeps the menu honest after System Settings permission changes.
    func refreshPermissionStatus() {
        accessibilityTrusted = AccessibilityPermissionChecker.isTrusted(prompt: false)
    }

    /// Diagnostics are refreshed on demand because IOKit registry state can change after sleep, unlock, or hardware resets.
    func refreshDiagnostics() {
        let currentLevel = try? controller.getBrightness()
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

    /// Quitting stops the control loop first so the process exits without a final delayed hardware event.
    func quit() {
        engine.stop()
        NSApplication.shared.terminate(nil)
    }

    /// Persisting and applying together prevents the UI from showing a state that the engine is not using.
    private func saveAndApply() {
        store.save(preferences)
        restartEngineIfNeeded()
    }

    /// Runtime gating keeps battery-saver pauses and missing permissions from racing the user's saved enabled state.
    private func restartEngineIfNeeded() {
        refreshPermissionStatus()

        guard preferences.isEnabled else {
            engine.stop()
            statusMessage = "Paused"
            refreshDiagnostics()
            return
        }

        guard accessibilityTrusted else {
            engine.stop()
            statusMessage = "Accessibility permission needed"
            refreshDiagnostics()
            return
        }

        guard !shouldPauseForBatterySaver else {
            engine.stop()
            statusMessage = "Paused for Battery Saver"
            refreshDiagnostics()
            return
        }

        engine.start(level: preferences.dimLevel)
        statusMessage = "Holding \(preferences.dimLevel.displayName)"
        refreshDiagnostics()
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
