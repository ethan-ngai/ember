import Foundation

/// Maintains below-minimum keyboard illumination by repeatedly entering CoreBrightness' off animation.
final class SubMinimumEngine {
    private let controller: KeyboardBrightnessBackend
    private var cycleTimer: DispatchSourceTimer?
    private var restoreBrightness: Double?
    private var generation = 0
    private(set) var isRunning = false

    /// The engine depends only on CoreBrightness writes so media-key loops cannot reappear here.
    init(controller: KeyboardBrightnessBackend) {
        self.controller = controller
    }

    /// Starting saves the user's current level once, then begins a stable timer that triggers the off fade.
    func start(level: SubMinimumLevel) -> Bool {
        let profile = level.coreBrightnessFadeProfile

        do {
            if restoreBrightness == nil {
                restoreBrightness = try controller.getBrightness()
            }

            try controller.setBrightness(profile.anchorBrightness)
            isRunning = true
            installTimer(profile: profile)
            return true
        } catch {
            cycleTimer?.cancel()
            cycleTimer = nil
            isRunning = false
            return false
        }
    }

    /// Stopping restores the pre-enable level once so user brightness is not left at Ember's low target.
    func stop() {
        generation += 1
        cycleTimer?.cancel()
        cycleTimer = nil

        if let restoreBrightness {
            try? controller.setBrightness(restoreBrightness)
        }

        restoreBrightness = nil
        isRunning = false
    }

    /// A single dispatch timer keeps cadence stable enough that brightness pulses blend instead of visibly blinking.
    private func installTimer(profile: CoreBrightnessFadeProfile) {
        generation += 1
        let activeGeneration = generation

        cycleTimer?.cancel()
        scheduleFade(profile: profile, generation: activeGeneration)

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .milliseconds(profile.timerIntervalMs),
            repeating: .milliseconds(profile.timerIntervalMs),
            leeway: .milliseconds(profile.timerLeewayMs)
        )
        timer.setEventHandler { [weak self] in
            self?.performCycle(profile: profile, generation: activeGeneration)
        }
        cycleTimer = timer
        timer.resume()
    }

    /// Each cycle anchors at the lowest normal level, then asks CoreBrightness to perform the off animation.
    private func performCycle(profile: CoreBrightnessFadeProfile, generation activeGeneration: Int) {
        guard isRunning, activeGeneration == generation else {
            return
        }

        do {
            try controller.setBrightness(profile.anchorBrightness)
        } catch {
            stop()
            return
        }

        scheduleFade(profile: profile, generation: activeGeneration)
    }

    /// Delaying the off write gives the anchor write enough time to start the next visible fade cycle.
    private func scheduleFade(profile: CoreBrightnessFadeProfile, generation activeGeneration: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(profile.anchorHoldIntervalMs)) { [weak self] in
            guard let self, self.isRunning, activeGeneration == self.generation else {
                return
            }

            do {
                try self.controller.setBrightness(0, fadeSpeed: profile.fadeSpeed)
            } catch {
                self.stop()
            }
        }
    }
}
