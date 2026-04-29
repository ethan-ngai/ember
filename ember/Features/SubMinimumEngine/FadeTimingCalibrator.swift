import Foundation

/// Produces timing profiles for the fade-interrupt loop while keeping calibration policy outside the engine.
final class FadeTimingCalibrator {
    private let controller: KeyboardBrightnessBackend

    /// The controller is injected so calibration can reuse the same backend selection as normal operation.
    init(controller: KeyboardBrightnessBackend) {
        self.controller = controller
    }

    /// Calibration uses low-duty canned timings until visual feedback can be safely measured or user-rated.
    func calibrate() throws -> CalibrationProfile {
        try controller.turnOff()
        Thread.sleep(forTimeInterval: 0.12)
        try controller.stepUp()
        Thread.sleep(forTimeInterval: 0.018)
        try controller.stepDown()

        return CalibrationProfile(
            veryLow: HoldProfile(interruptDelayMs: 5, correctionIntervalMs: 28),
            low: HoldProfile(interruptDelayMs: 7, correctionIntervalMs: 22),
            mediumLow: HoldProfile(interruptDelayMs: 9, correctionIntervalMs: 16),
            calibratedAt: Date()
        )
    }
}
