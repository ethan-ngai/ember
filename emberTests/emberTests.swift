import Foundation
import Testing
@testable import ember

struct emberTests {

    // MARK: - Strobe fallback (no duty probe)

    @Test @MainActor func strobeUsesCoalescedCoreBrightnessFadeCycles() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let engine = SubMinimumEngine(backend: backend)

        let profile = SubMinimumProfile(position: SubMinimumLevel.level8.position)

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

        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumLevel.level7.position)))
        try await Task.sleep(for: .milliseconds(10))
        let writesBeforeUpdate = backend.writes

        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumLevel.level8.position)))
        let writesAfterUpdate = backend.writes

        #expect(writesAfterUpdate.count == writesBeforeUpdate.count)

        engine.stop()
    }

    @Test @MainActor func slowAnchorWritesNeitherBurstNorDropPulses() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5, nonzeroWriteDelayMs: 20)
        let engine = SubMinimumEngine(backend: backend)

        let anchor = 1.0 / 16.0
        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumLevel.level8.position)))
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
        let profile = SubMinimumProfile(position: SubMinimumLevel.level8.position)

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

        let profile = SubMinimumProfile(position: SubMinimumLevel.level8.position)
        let target = try #require(profile.servoTargetDuty)
        #expect(target > 1)
        #expect(target < 69)

        #expect(engine.start(profile: profile))
        try await Task.sleep(for: .milliseconds(40))
        engine.stop()

        // Start writes the up-anchor, then the first ticks must retarget to 0 with an animated fade.
        #expect(backend.writes.first?.value == 1.0 / 16.0)
        #expect(backend.writes.contains { $0.value == 0 && $0.fadeSpeed > 0 })
    }

    @Test @MainActor func servoHoldsQuietlyInsideSetpointBand() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let profile = SubMinimumProfile(position: SubMinimumLevel.level8.position)
        let engine = SubMinimumEngine(
            backend: backend,
            dutyProbe: StubDutyProbe(reading: KeyboardDutyReading(duty: try #require(profile.servoTargetDuty), isEnabled: true))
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

        // The gated-boundary position is the dimmest steady (servo) level, duty 1.
        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumProfile.gatedZoneUpperBound)))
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
        let heldProfile = SubMinimumProfile(position: SubMinimumLevel.level8.position)
        let probe = StubDutyProbe(reading: KeyboardDutyReading(duty: try #require(heldProfile.servoTargetDuty), isEnabled: true))
        let engine = SubMinimumEngine(backend: backend, dutyProbe: probe)

        #expect(engine.start(profile: heldProfile))
        try await Task.sleep(for: .milliseconds(50))

        // A slider drag re-enters start; the running servo must adopt the setpoint in place.
        #expect(engine.start(profile: SubMinimumProfile(position: SubMinimumProfile.gatedZoneUpperBound)))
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

            // A profile update on a running engine must not re-claim the backlight - including
            // position 0.2, which crosses into the gated zone and swaps control laws.
            #expect(engine.start(profile: SubMinimumProfile(position: 0.2)))
            #expect(backend.beginExclusiveControlCount == 1)

            engine.stop()
            #expect(backend.endExclusiveControlCount == 1)
        }
    }

    @Test @MainActor func gatedPulsesHopPhaseWhenAFrameEscapesAboveDutyOne() async throws {
        // An escaped (duty >= 2) frame is visible to the probe; the pulse grid must hop +4 ms so
        // the write phase leaves the latch window. A clean duty-1 pulse train must not hop.
        let gated = SubMinimumProfile(position: 0)
        var meanIntervals: [Double] = []

        for reading in [
            KeyboardDutyReading(duty: 2, isEnabled: true),
            KeyboardDutyReading(duty: 1, isEnabled: true),
        ] {
            let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
            let engine = SubMinimumEngine(backend: backend, dutyProbe: StubDutyProbe(reading: reading))

            #expect(engine.start(profile: gated))
            try await Task.sleep(for: .milliseconds(480))
            engine.stop()

            let anchorTimes = backend.writes.filter { $0.value == 1.0 / 16.0 }.map(\.timestamp)
            let intervals = zip(anchorTimes, anchorTimes.dropFirst()).map { ($1 - $0) * 1_000 }
            #expect(intervals.count >= 4)
            meanIntervals.append(intervals.reduce(0, +) / Double(intervals.count))
        }

        // Escaping every cycle stretches the mean period by the nudge; clean cycles stay on grid.
        #expect(meanIntervals[0] > 69.2)
        #expect(meanIntervals[1] < 69.2)
    }

    @Test @MainActor func engineSwapsControlLawsAcrossTheGatedBoundary() async throws {
        let backend = RecordingBrightnessBackend(initialBrightness: 0.5)
        let steady = SubMinimumProfile(position: SubMinimumLevel.level8.position)
        let probe = StubDutyProbe(
            reading: KeyboardDutyReading(duty: try #require(steady.servoTargetDuty), isEnabled: true)
        )
        let engine = SubMinimumEngine(backend: backend, dutyProbe: probe)

        #expect(engine.start(profile: steady))
        try await Task.sleep(for: .milliseconds(40))
        let writesWhileServoing = backend.writes.count

        // Dropping below steady duty 1 must swap the servo out for gated pulses in place.
        #expect(engine.start(profile: SubMinimumProfile(position: 0)))
        try await Task.sleep(for: .milliseconds(180))
        let writesWhileGated = backend.writes.count
        #expect(writesWhileGated > writesWhileServoing + 2)

        // Returning above the boundary hands control back to the servo, which sits quietly at the
        // setpoint after its single re-anchor write (slack covers one straddling gated pulse).
        #expect(engine.start(profile: steady))
        try await Task.sleep(for: .milliseconds(80))
        #expect(backend.writes.count <= writesWhileGated + 3)

        #expect(backend.beginExclusiveControlCount == 1)
        engine.stop()
        #expect(backend.endExclusiveControlCount == 1)
    }

    // MARK: - Profile model

    @Test func servoDutyMapsPositionsGeometricallyAcrossTheHiddenRange() {
        #expect(KeyboardBacklightHardware.servoDuty(forPosition: 0) == 1)
        #expect(KeyboardBacklightHardware.servoDuty(forPosition: 1) == 69)
        // Geometric spacing: equal slider steps multiply duty by a constant factor.
        let mid = KeyboardBacklightHardware.servoDuty(forPosition: 0.5)
        #expect(mid >= 7 && mid <= 9)
        // Steady anchors span the full hidden duty range monotonically, starting at the floor.
        let duties = SubMinimumLevel.allCases.compactMap {
            SubMinimumProfile(position: $0.position).servoTargetDuty
        }
        #expect(duties.count == SubMinimumLevel.allCases.count - SubMinimumProfile.gatedAnchorCount)
        #expect(duties.first == 1)
        #expect(duties.last == 69)
        #expect(duties == duties.sorted())
    }

    @Test func gatedAnchorsExtendBelowTheSteadyDutyFloor() {
        let profiles = SubMinimumLevel.allCases.map { SubMinimumProfile(position: $0.position) }
        let gated = Array(profiles.prefix(SubMinimumProfile.gatedAnchorCount))

        // Below steady duty 1 light is temporal: one lit frame per whole-frame cycle. Cycles are
        // exact 60 Hz frame multiples (4, 3, 2) so the pulse train cannot beat against backlightd's
        // render clock, and the fundamentals stay at 15/20/30 Hz.
        #expect(gated.allSatisfy { $0.servoTargetDuty == nil })
        #expect(gated.map(\.cycleIntervalMs) == [67, 50, 33])
        #expect(gated.allSatisfy { $0.anchorHoldIntervalMs == 2 })

        // The first steady anchor is duty 1, so brightness ascends 1/4, 1/3, 1/2, then 1x the floor.
        #expect(profiles[SubMinimumProfile.gatedAnchorCount].servoTargetDuty == 1)
    }

    @Test func shippedStrobeAnchorsKeepMeasuredCadence() {
        let profiles = SubMinimumLevel.allCases.map { SubMinimumProfile(position: $0.position) }
        let steady = Array(profiles.dropFirst(SubMinimumProfile.gatedAnchorCount))

        #expect(steady.map(\.timerIntervalMs) == [66, 61, 57, 52, 47, 43, 38, 34, 30, 26])
        #expect(steady.map(\.anchorHoldIntervalMs) == [2, 2, 2, 2, 2, 2, 3, 4, 5, 6])
        // Measured on hardware: backlightd's up-ramp starts at PWM duty 1/960 only at fade durations
        // >= 6 ms; shorter fades start at duty 2-69, which renders as intermittent visible flashes.
        #expect(profiles.allSatisfy { $0.fadeSpeed >= 6 })

        let deltas = zip(steady, steady.dropFirst()).map { $0.timerIntervalMs - $1.timerIntervalMs }
        #expect(deltas.allSatisfy { $0 == 4 || $0 == 5 })
    }

    @Test func continuousPositionsInterpolateBetweenMeasuredAnchors() {
        let darkest = SubMinimumProfile(position: 0)
        let boundary = SubMinimumProfile(position: SubMinimumProfile.gatedZoneUpperBound)
        let middle = SubMinimumProfile(position: 0.625)
        let brightest = SubMinimumProfile(position: 1)

        #expect(darkest.servoTargetDuty == nil)
        #expect(darkest.timerIntervalMs == 67)
        #expect(boundary.servoTargetDuty == 1)
        #expect(boundary.timerIntervalMs == 66)
        #expect(middle.timerIntervalMs < boundary.timerIntervalMs)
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
        #expect(UserBrightnessRange.subMinimumPosition(forSliderPosition: UserBrightnessRange.subMinimumSliderLowerBound) == 0)
        #expect(UserBrightnessRange.subMinimumPosition(forSliderPosition: 0.5) == 1)

        #expect(UserBrightnessRange.regularBrightness(forSliderPosition: 0.5) == 1.0 / 16.0)
        #expect(UserBrightnessRange.regularBrightness(forSliderPosition: 1) == 1)
        #expect(UserBrightnessRange.sliderPosition(forRegularBrightness: 1.0 / 16.0) == 0.5)
        #expect(UserBrightnessRange.sliderPosition(forRegularBrightness: 1) == 1)

        #expect(UserBrightnessRange.tickPositions.contains(KeyboardBrightnessPreset.off.brightnessPosition))
        #expect(UserBrightnessRange.tickPositions.contains(KeyboardBrightnessPreset.minimum.brightnessPosition))
        #expect(KeyboardBrightnessPreset.off.brightnessPosition < KeyboardBrightnessPreset.minimum.brightnessPosition)
        #expect(UserBrightnessRange.tickPositions.contains(UserBrightnessRange.subMinimumSliderUpperBound))
        #expect(UserBrightnessRange.tickPositions.contains(1))
        #expect(UserBrightnessRange.firstSubMinimumTickPosition < UserBrightnessRange.subMinimumSliderUpperBound)
        #expect(UserBrightnessRange.isSubMinimum(UserBrightnessRange.firstSubMinimumTickPosition))
        let snappedSubMinimumPosition = UserBrightnessRange.subMinimumPosition(forSliderPosition: 0.26)
        #expect(
            UserBrightnessRange.snappedSliderPosition(0.26)
                == UserBrightnessRange.sliderPosition(
                    forSubMinimumPosition: SubMinimumLevel.nearest(position: snappedSubMinimumPosition).position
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
        preferences.selectedPreset = nil
        preferences.pauseOnBatterySaver = false
        preferences.keyboardBrightnessShortcutsEnabled = true
        preferences.keyboardBrightnessShortcutModifier = .command
        preferences.automation.disableOnExternalKeyboard = true
        preferences.automation.enableDuringTimeRange = true
        preferences.automation.timeRangePreset = .night
        preferences.automation.startTime = EmberAutomationTime(hour: 21, minute: 30)
        store.save(preferences)

        #expect(store.load() == preferences)
    }

    @Test func presetsUseEqualHiddenRangeSpacing() {
        #expect(KeyboardBrightnessPreset.off.writesHardwareOff)
        #expect(!KeyboardBrightnessPreset.minimum.writesHardwareOff)
        #expect(KeyboardBrightnessPreset.standard.brightnessPosition == UserBrightnessRange.subMinimumSliderUpperBound)

        let minimum = KeyboardBrightnessPreset.minimum.brightnessPosition
        let night = KeyboardBrightnessPreset.night.brightnessPosition
        let dim = KeyboardBrightnessPreset.dim.brightnessPosition
        let standard = KeyboardBrightnessPreset.standard.brightnessPosition
        let spacing = night - minimum

        #expect(abs(spacing - (dim - night)) < 0.000_001)
        #expect(abs(spacing - (standard - dim)) < 0.000_001)
    }

    @Test func sliderTicksResolveToDisplayPresets() {
        #expect(KeyboardBrightnessPreset.sliderPreset(at: KeyboardBrightnessPreset.off.brightnessPosition) == .off)
        #expect(KeyboardBrightnessPreset.sliderPreset(at: KeyboardBrightnessPreset.minimum.brightnessPosition) == .minimum)
        #expect(KeyboardBrightnessPreset.sliderPreset(at: KeyboardBrightnessPreset.night.brightnessPosition) == .night)
        #expect(KeyboardBrightnessPreset.sliderPreset(at: KeyboardBrightnessPreset.dim.brightnessPosition) == .dim)
        #expect(KeyboardBrightnessPreset.sliderPreset(at: KeyboardBrightnessPreset.standard.brightnessPosition) == .standard)
        #expect(KeyboardBrightnessPreset.sliderPreset(at: 1) == nil)
    }

    @Test func automationTimeRangeSupportsOvernightWindows() throws {
        let calendar = Calendar(identifier: .gregorian)
        var automation = EmberAutomationPreferences.defaults
        automation.startTime = EmberAutomationTime(hour: 22)
        automation.endTime = EmberAutomationTime(hour: 7)

        let lateNight = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 23)))
        let earlyMorning = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 6)))
        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 12)))

        #expect(automation.contains(date: lateNight, calendar: calendar))
        #expect(automation.contains(date: earlyMorning, calendar: calendar))
        #expect(!automation.contains(date: noon, calendar: calendar))
    }

    @Test func automationTimeRangeSchedulesNextBoundary() throws {
        let calendar = Calendar(identifier: .gregorian)
        var automation = EmberAutomationPreferences.defaults
        automation.enableDuringTimeRange = true
        automation.startTime = EmberAutomationTime(hour: 22)
        automation.endTime = EmberAutomationTime(hour: 7)

        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 12)))
        let lateNight = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6, hour: 23)))

        let nextStart = try #require(automation.nextTimeBoundary(after: noon, calendar: calendar))
        let nextEnd = try #require(automation.nextTimeBoundary(after: lateNight, calendar: calendar))

        #expect(calendar.component(.hour, from: nextStart) == 22)
        #expect(calendar.component(.day, from: nextStart) == 6)
        #expect(calendar.component(.hour, from: nextEnd) == 7)
        #expect(calendar.component(.day, from: nextEnd) == 7)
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
        #expect(decoded.selectedPreset == nil)
        #expect(decoded.automation == .defaults)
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
