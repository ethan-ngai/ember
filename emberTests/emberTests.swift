import Foundation
import Testing
@testable import ember

struct emberTests {

    // MARK: - Strobe fallback (no duty probe)

    @Test @MainActor func strobeUsesCoalescedCoreBrightnessFadeCycles() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(backend: backend)

        let profile = SubMinimumProfile(position: SubMinimumLevel.level5.position)

        #expect(profile.timerIntervalMs == 47)
        #expect(profile.anchorHoldIntervalMs == 2)
        #expect(profile.fadeSpeed == 8)
        #expect(engine.start(profile: profile))
        #expect(backend.writes.count == 1)
        #expect(backend.writes.first?.value == 1.0 / 16.0)
        #expect(backend.writes.first?.fadeSpeed == profile.fadeSpeed)

        try await Task.sleep(for: .milliseconds(20))
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed == profile.fadeSpeed })

        engine.stop()
        #expect(backend.writes.last?.value == 0.5)
    }

    @Test @MainActor func strobeProfileUpdatesRetimeWithoutReflashingAnchor() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(backend: backend)

        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumLevel.level4.position)))
        try await Task.sleep(for: .milliseconds(10))
        let writesBeforeUpdate = backend.writes

        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumLevel.level5.position)))
        let writesAfterUpdate = backend.writes

        #expect(writesAfterUpdate.count == writesBeforeUpdate.count)

        engine.stop()
    }

    @Test @MainActor func slowAnchorWritesNeitherBurstNorDropPulses() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5, nonzeroWriteDelayMs: 20)
        let engine = SubMinimumEngine(backend: backend)

        let anchor = 1.0 / 16.0
        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumLevel.level5.position)))
        try await Task.sleep(for: .milliseconds(125))
        engine.stop()

        // Slow writes shift individual pulses but the absolute timer grid bounds how many can occur,
        // and every anchor must be followed by an off fade before the next anchor - no bright bursts.
        let pulseWrites = backend.writes.filter { $0.value == anchor || $0.value == 0 }
        let anchorCount = pulseWrites.filter { $0.value == anchor }.count
        #expect(anchorCount >= 1)
        #expect(anchorCount <= 4)

        var previousWasAnchor = false
        for write in pulseWrites {
            if write.value == anchor {
                #expect(!previousWasAnchor)
                previousWasAnchor = true
            } else {
                previousWasAnchor = false
            }
        }
    }

    @Test @MainActor func strobeSteadyStateCadenceStaysOnTheTimerGrid() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(backend: backend)

        let anchor = 1.0 / 16.0
        let profile = SubMinimumProfile(position: SubMinimumLevel.level5.position)

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(500))
        engine.stop()

        let anchorTimes = backend.writes.filter { $0.value == anchor }.map(\.timestamp)
        let intervals = zip(anchorTimes, anchorTimes.dropFirst()).map { ($1 - $0) * 1_000 }
        #expect(intervals.count >= 8)
        // Dropped pulses read as dark flashes; doubled-up pulses read as bright flashes. Either shows
        // up here as an interval far from the 47 ms grid even under test-host scheduling noise.
        #expect(intervals.allSatisfy { $0 > Double(profile.timerIntervalMs) * 0.7 })
        #expect(intervals.allSatisfy { $0 < Double(profile.timerIntervalMs) * 1.5 })

        // The bright window (anchor to off fade) is what the eye integrates; it must stay near the
        // configured hold rather than wandering with dispatch scheduling slop.
        let pulseWrites = backend.writes.filter { $0.value == anchor || $0.value == 0 }
        var brightWindowsMs: [Double] = []
        for (current, next) in zip(pulseWrites, pulseWrites.dropFirst()) where current.value == anchor && next.value == 0 {
            brightWindowsMs.append((next.timestamp - current.timestamp) * 1_000)
        }
        // The first cycle's off fade is dispatch-scheduled by design; steady-state windows are precise.
        let steadyStateWindows = brightWindowsMs.dropFirst()
        #expect(steadyStateWindows.count >= 7)
        #expect(steadyStateWindows.allSatisfy { $0 >= Double(profile.anchorHoldIntervalMs) })
        #expect(steadyStateWindows.allSatisfy { $0 < Double(profile.anchorHoldIntervalMs) + 4 })
    }

    // MARK: - Servo (duty probe present)

    @Test @MainActor func servoSteersDownWhenDutyExceedsSetpoint() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        // Hardware reports the native minimum; the servo must fade down toward its sub-minimum setpoint.
        let probe = StubDutyProbe(reading: KeyboardDutyReading(duty: 69, isEnabled: true))
        let engine = SubMinimumEngine(backend: backend, dutyProbe: probe)

        let profile = SubMinimumProfile(position: SubMinimumLevel.level5.position)
        #expect(profile.servoTargetDuty > 1)
        #expect(profile.servoTargetDuty < 69)

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(40))
        engine.stop()

        // Start writes the up-anchor, then the first ticks must retarget to 0 with an animated fade.
        #expect(backend.writes.first?.value == 1.0 / 16.0)
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed > 0 })
    }

    @Test @MainActor func servoHoldsQuietlyInsideSetpointBand() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let profile = SubMinimumProfile(position: SubMinimumLevel.level5.position)
        let engine = SubMinimumEngine(
            backend: backend,
            dutyProbe: StubDutyProbe(reading: KeyboardDutyReading(duty: profile.servoTargetDuty, isEnabled: true))
        )

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(60))
        engine.stop()

        // Only the initial up-anchor and the stop restore may write; a duty at setpoint needs no correction.
        let corrections = backend.writes.dropFirst().filter { $0.value != 0.5 }
        #expect(corrections.isEmpty)
    }

    @Test @MainActor func servoRetriesWithBackoffWhenHardwareStalls() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        // The duty never moves no matter what is written - the idle-dim suppression failure mode.
        let probe = StubDutyProbe(reading: KeyboardDutyReading(duty: 69, isEnabled: true))
        let engine = SubMinimumEngine(backend: backend, dutyProbe: probe)

        #expect(engine.start(profile: SubMinimumProfile(position: 0)))
        try await Task.sleep(for: .milliseconds(500))
        engine.stop()

        // A stalled hold must be retried (recovery) but with growing spacing (no write spam):
        // naive re-steering every 8 ms tick would produce ~60 writes here.
        let downWrites = backend.writes.filter { $0.value == 0 }
        #expect(downWrites.count >= 2)
        #expect(downWrites.count <= 6)
    }

    @Test @MainActor func servoFollowsSetpointChangesWithoutRestartOrReflash() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let heldProfile = SubMinimumProfile(position: SubMinimumLevel.level5.position)
        let probe = StubDutyProbe(reading: KeyboardDutyReading(duty: heldProfile.servoTargetDuty, isEnabled: true))
        let engine = SubMinimumEngine(backend: backend, dutyProbe: probe)

        #expect(engine.start(profile: heldProfile))
        try await Task.sleep(for: .milliseconds(50))

        // A slider drag re-enters start; the running servo must adopt the setpoint in place.
        #expect(engine.start(profile: SubMinimumProfile(position: 0)))
        try await Task.sleep(for: .milliseconds(50))
        engine.stop()

        // The held duty is now above the new setpoint, so the servo steers down - and the single
        // anchor write proves the update neither restarted the engine nor reflashed the keyboard.
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed > 0 })
        #expect(backend.writes.filter { $0.value == 1.0 / 16.0 }.count == 1)
    }

    @Test @MainActor func engineBalancesExclusiveControlAcrossStartAndStop() async throws {
        for probe in [StubDutyProbe(reading: KeyboardDutyReading(duty: 5, isEnabled: true)), nil] {
            let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
            let engine = SubMinimumEngine(backend: backend, dutyProbe: probe)

            #expect(engine.start(profile: SubMinimumProfile(position: 0.5)))
            #expect(backend.beginExclusiveControlCount == 1)
            #expect(backend.endExclusiveControlCount == 0)

            // A profile update on a running engine must not re-claim the backlight.
            #expect(engine.start(profile: SubMinimumProfile(position: 0.2)))
            #expect(backend.beginExclusiveControlCount == 1)

            engine.stop()
            #expect(backend.endExclusiveControlCount == 1)
        }
    }

    // MARK: - Profile model

    @Test func servoDutyMapsPositionsGeometricallyAcrossTheHiddenRange() {
        #expect(KeyboardBacklightHardware.servoDuty(forPosition: 0) == 1)
        #expect(KeyboardBacklightHardware.servoDuty(forPosition: 1) == 69)
        // Geometric spacing: equal slider steps multiply duty by a constant factor.
        let mid = KeyboardBacklightHardware.servoDuty(forPosition: 0.5)
        #expect(mid >= 7 && mid <= 9)
        let duties = SubMinimumLevel.allCases.map {
            KeyboardBacklightHardware.servoDuty(forPosition: $0.position)
        }
        #expect(duties == duties.sorted())
    }

    @Test func shippedStrobeAnchorsKeepMeasuredCadence() {
        let profiles = SubMinimumLevel.allCases.map { SubMinimumProfile(position: $0.position) }

        #expect(profiles.map(\.timerIntervalMs) == [66, 61, 57, 52, 47, 43, 38, 34, 30, 26])
        #expect(profiles.map(\.anchorHoldIntervalMs) == [2, 2, 2, 2, 2, 2, 3, 4, 5, 6])
        // Measured on hardware: backlightd's up-ramp starts at PWM duty 1/960 only at fade durations
        // >= 6 ms; shorter fades start at duty 2-69, which renders as intermittent visible flashes.
        #expect(profiles.allSatisfy { $0.fadeSpeed >= 6 })

        let deltas = zip(profiles, profiles.dropFirst()).map { $0.timerIntervalMs - $1.timerIntervalMs }
        #expect(deltas.allSatisfy { $0 == 4 || $0 == 5 })
    }

    @Test func continuousPositionsInterpolateBetweenMeasuredAnchors() {
        let darkest = SubMinimumProfile(position: 0)
        let middle = SubMinimumProfile(position: 0.5)
        let brightest = SubMinimumProfile(position: 1)

        #expect(darkest.timerIntervalMs == 66)
        #expect(darkest.anchorHoldIntervalMs == 2)
        #expect(middle.timerIntervalMs < darkest.timerIntervalMs)
        #expect(middle.timerIntervalMs > brightest.timerIntervalMs)
        #expect(brightest.timerIntervalMs == 26)
        #expect(brightest.anchorHoldIntervalMs == 6)
    }

    // MARK: - Preferences

    @Test func brightnessSliderSplitsSubMinimumAndRegularRanges() {
        #expect(UserBrightnessRange.isSubMinimum(0))
        #expect(UserBrightnessRange.isSubMinimum(0.49))
        #expect(!UserBrightnessRange.isSubMinimum(0.5))
        #expect(!UserBrightnessRange.isSubMinimum(1))

        #expect(UserBrightnessRange.subMinimumPosition(forSliderPosition: 0) == 0)
        #expect(UserBrightnessRange.subMinimumPosition(forSliderPosition: 0.25) == 0.5)
        #expect(UserBrightnessRange.subMinimumPosition(forSliderPosition: 0.5) == 1)

        #expect(UserBrightnessRange.regularBrightness(forSliderPosition: 0.5) == 1.0 / 16.0)
        #expect(UserBrightnessRange.regularBrightness(forSliderPosition: 1) == 1)
        #expect(UserBrightnessRange.sliderPosition(forRegularBrightness: 1.0 / 16.0) == 0.5)
        #expect(UserBrightnessRange.sliderPosition(forRegularBrightness: 1) == 1)

        #expect(UserBrightnessRange.tickPositions.contains(0))
        #expect(UserBrightnessRange.tickPositions.contains(UserBrightnessRange.subMinimumSliderUpperBound))
        #expect(UserBrightnessRange.tickPositions.contains(1))
        #expect(UserBrightnessRange.firstSubMinimumTickPosition < UserBrightnessRange.subMinimumSliderUpperBound)
        #expect(UserBrightnessRange.isSubMinimum(UserBrightnessRange.firstSubMinimumTickPosition))
        #expect(
            UserBrightnessRange.snappedSliderPosition(0.26)
                == UserBrightnessRange.sliderPosition(
                    forSubMinimumPosition: SubMinimumLevel.nearest(position: 0.52).position
                )
        )
        #expect(UserBrightnessRange.snappedSliderPosition(0.51) == UserBrightnessRange.subMinimumSliderUpperBound)
    }

    @Test func shortcutStepsThroughVisibleBrightnessStops() {
        let nativeMinimum = UserBrightnessRange.subMinimumSliderUpperBound
        let firstNormalStep = UserBrightnessRange.sliderPosition(forRegularBrightness: 2.0 / 16.0)

        #expect(
            UserBrightnessRange.sliderPosition(afterStepping: nativeMinimum, action: .increase)
                == firstNormalStep
        )
        #expect(
            UserBrightnessRange.sliderPosition(afterStepping: nativeMinimum, action: .decrease)
                == UserBrightnessRange.firstSubMinimumTickPosition
        )
        #expect(UserBrightnessRange.sliderPosition(afterStepping: 0, action: .decrease) == 0)
        #expect(UserBrightnessRange.sliderPosition(afterStepping: 1, action: .increase) == 1)
    }

    @Test @MainActor func preferencesRoundTripThroughStore() {
        let suiteName = "ember.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = PreferencesStore(defaults: defaults)

        #expect(store.load() == .defaults)

        var preferences = EmberPreferences.defaults
        preferences.brightnessPosition = 0.25
        preferences.pauseOnBatterySaver = false
        preferences.keyboardBrightnessShortcutsEnabled = true
        preferences.keyboardBrightnessShortcutModifier = .command
        store.save(preferences)

        #expect(store.load() == preferences)
    }

    @Test @MainActor func legacyPreferenceBlobsDecodeIgnoringRetiredKeys() throws {
        // A pre-restructure blob: retired keys (calibration, backend metadata, stored dimLevel) must
        // be ignored while the surviving fields decode intact.
        let legacy = """
        {
            "isEnabled": true,
            "dimLevel": "mediumLow",
            "dimLevelPosition": 0.5,
            "launchAtLogin": true,
            "pauseOnBatterySaver": false,
            "advancedTuningEnabled": true,
            "preferredBackend": "automatic",
            "lastKnownPWMTotalPeriod": 960,
            "lastSuccessfulStrategy": "coreBrightnessFadeLoop",
            "calibrationProfile": { "minimum": { "interruptDelayMs": 2 } }
        }
        """
        let decoded = try JSONDecoder().decode(EmberPreferences.self, from: Data(legacy.utf8))

        #expect(decoded.brightnessPosition == 0.25)
        #expect(decoded.isSubMinimum)
        #expect(decoded.launchAtLogin == true)
        #expect(decoded.pauseOnBatterySaver == false)
        #expect(decoded.keyboardBrightnessShortcutsEnabled == false)
        #expect(decoded.keyboardBrightnessShortcutModifier == .option)
    }

    @Test @MainActor func disabledLegacyBlobsDecodeToNativeMinimumBoundary() throws {
        let legacy = """
        {
            "isEnabled": false,
            "dimLevelPosition": 0.25,
            "launchAtLogin": false,
            "pauseOnBatterySaver": true
        }
        """
        let decoded = try JSONDecoder().decode(EmberPreferences.self, from: Data(legacy.utf8))

        #expect(decoded.brightnessPosition == UserBrightnessRange.subMinimumSliderUpperBound)
        #expect(!decoded.isSubMinimum)
    }
}

/// Mutable hardware-duty stub for servo tests.
private final class StubDutyProbe: KeyboardDutyProbing {
    private let lock = NSLock()
    private var storedReading: KeyboardDutyReading

    init(reading: KeyboardDutyReading) {
        storedReading = reading
    }

    var reading: KeyboardDutyReading {
        get { lock.withLock { storedReading } }
        set { lock.withLock { storedReading = newValue } }
    }

    func dutyReading() -> KeyboardDutyReading? {
        reading
    }
}

/// Records writes without touching real keyboard brightness.
private final class RecordingBrightnessBackend: KeyboardBrightnessBackend {
    private let lock = NSLock()
    private var recordedWrites: [(value: Double, fadeSpeed: Int32, timestamp: TimeInterval)] = []
    private var recordedBeginCount = 0
    private var recordedEndCount = 0
    private var brightness: Double
    private let nonzeroWriteDelayMs: Int

    var writes: [(value: Double, fadeSpeed: Int32, timestamp: TimeInterval)] {
        lock.withLock { recordedWrites }
    }

    var beginExclusiveControlCount: Int {
        lock.withLock { recordedBeginCount }
    }

    var endExclusiveControlCount: Int {
        lock.withLock { recordedEndCount }
    }

    /// Stable restore point for stop assertions.
    init(initialBrightness: Double, nonzeroWriteDelayMs: Int = 0) {
        brightness = initialBrightness
        self.nonzeroWriteDelayMs = nonzeroWriteDelayMs
    }

    /// Last known value for pre-enable restore reads.
    func getBrightness() throws -> Double {
        lock.withLock { brightness }
    }

    /// Immediate writes match CoreBrightnessBackend fade speed.
    func setBrightness(_ value: Double) throws {
        try setBrightness(value, fadeSpeed: 0)
    }

    /// Captures fade speed and monotonic timestamp for cadence assertions.
    func setBrightness(_ value: Double, fadeSpeed: Int32) throws {
        lock.withLock {
            if value > 0, nonzeroWriteDelayMs > 0 {
                Thread.sleep(forTimeInterval: Double(nonzeroWriteDelayMs) / 1_000)
            }
            brightness = value
            recordedWrites.append((value, fadeSpeed, ProcessInfo.processInfo.systemUptime))
        }
    }

    func beginExclusiveControl() {
        lock.withLock { recordedBeginCount += 1 }
    }

    func endExclusiveControl() {
        lock.withLock { recordedEndCount += 1 }
    }
}
