import Foundation

/// Maintains below-minimum keyboard illumination by repeatedly entering and interrupting the native fade-to-off path.
final class SubMinimumEngine {
    private let controller: KeyboardBrightnessBackend
    private var profileProvider: () -> CalibrationProfile
    private var loopTask: Task<Void, Never>?
    private(set) var isRunning = false

    /// Injecting profile lookup lets preference changes take effect without rebuilding the engine.
    init(
        controller: KeyboardBrightnessBackend,
        profileProvider: @escaping () -> CalibrationProfile
    ) {
        self.controller = controller
        self.profileProvider = profileProvider
    }

    /// Starting cancels any old loop first because overlapping pulses make perceived brightness climb quickly.
    func start(level: SubMinimumLevel) {
        stop()
        isRunning = true

        let profile = profileProvider().profile(for: level)
        loopTask = Task { [controller] in
            var cyclesSinceAnchor = 0

            while !Task.isCancelled {
                do {
                    if cyclesSinceAnchor == 0 {
                        try controller.turnOff()
                        try await Task.sleep(for: .milliseconds(120))
                    }

                    try controller.stepUp()
                    try await Task.sleep(for: .milliseconds(profile.interruptDelayMs))
                    try controller.stepDown()
                    try await Task.sleep(for: .milliseconds(profile.correctionIntervalMs))

                    cyclesSinceAnchor = (cyclesSinceAnchor + 1) % 180
                } catch {
                    cyclesSinceAnchor = 0
                    try? await Task.sleep(for: .milliseconds(1_000))
                }
            }
        }
    }

    /// Stopping the task leaves brightness untouched so user-initiated changes are not immediately overwritten.
    func stop() {
        loopTask?.cancel()
        loopTask = nil
        isRunning = false
    }

    /// Recalibration is a control-plane action, so the engine exposes a stop point for callers to run it without loop noise.
    func recalibrate() {
        stop()
    }
}
