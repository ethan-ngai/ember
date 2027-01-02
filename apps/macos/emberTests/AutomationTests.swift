import AppKit
import Testing
@testable import ember

/// `SimulatedBacklight` in real time, and safe to use from the engine's queue.
private nonisolated final class LiveBacklight: KeyboardBacklight, @unchecked Sendable {
    private let lock = NSLock()
    private let simulation: SimulatedBacklight
    private let start = ProcessInfo.processInfo.systemUptime
    private var isCommitted = true

    init(brightness: Double, canSetDuty: Bool) {
        simulation = SimulatedBacklight(brightness: brightness)
        self.canSetDuty = canSetDuty
    }

    private func now<Result>(_ body: (SimulatedBacklight) -> Result) -> Result {
        lock.withLock {
            simulation.advance(to: 100 + ProcessInfo.processInfo.systemUptime - start)
            return body(simulation)
        }
    }

    var duty: Int? { now(\.duty) }
    let canSetDuty: Bool
    func setDuty(_ duty: Int) { now { $0.setDuty(duty) } }
    var brightness: Double? { now(\.brightness) }
    /// What macOS was told to keep; nil while Ember is in charge.
    var released: Double? { now { isCommitted ? $0.brightness : nil } }
    var isDark: Bool { duty == 0 }

    func isShowing(_ level: KeyboardLevel) -> Bool {
        guard case .native(let wanted) = level, let brightness else { return false }
        return abs(brightness - wanted) < 0.0001
    }

    func fade(to brightness: Double, milliseconds: Int, commit: Bool) {
        now {
            $0.fade(to: brightness, milliseconds: milliseconds, commit: commit)
            isCommitted = commit
        }
    }

    func setIdleDimmingSuspended(_ suspended: Bool) {}
    func observeBrightness(_ handler: (@Sendable (Double) -> Void)?) {}
}

/// Runs the whole app model with a stand-in for the keyboard, the hardware state and the user's input.
@MainActor
private final class Rig {
    let backlight: LiveBacklight
    var met: Set<Condition> = []
    var light: [LightSource: Double] = [.room: 0.5, .screen: 0.5]
    var isNightShiftOn = false
    var sinceTyping = 0.0, sincePointer = 0.0
    private let suite = "ember.tests.automation-\(UUID())"
    private(set) var model: AppModel!

    init(canSetDuty: Bool = true, _ configure: (inout EmberSettings) -> Void) throws {
        backlight = LiveBacklight(brightness: 0.5, canSetDuty: canSetDuty)
        let store = SettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        var settings = EmberSettings()
        // Must not react to the developer's keys.
        settings.brightnessKeyModifiers = []
        configure(&settings)
        store.save(settings)
        store.saveFloorDuty(54.25)
        model = AppModel(
            backlight: .success(backlight), store: store,
            readConditions: { [unowned self] in met },
            secondsSinceInput: { [unowned self] in $0 == .typing ? sinceTyping : min(sinceTyping, sincePointer) },
            readLight: { [unowned self] in light[$0] },
            readNightShift: { [unowned self] in isNightShiftOn }
        )
        model.start()
    }

    /// Any observed notification makes Ember look at all conditions again.
    func change(_ conditions: Set<Condition>) async throws {
        met = conditions
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        try await settle()
    }

    func setNightShift(_ isOn: Bool) async throws {
        isNightShiftOn = isOn
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try await settle()
    }

    /// Long enough to notice different light and glide to it.
    func adapt() async throws { try await Task.sleep(for: .seconds(4)) }

    var depth: Double? { model.level.depth }

    func settle() async throws { try await Task.sleep(for: .seconds(1)) }

    /// The light has really arrived at the level.
    var isHolding: Bool { model.heldDuty != nil && model.heldDuty == backlight.duty && backlight.released == nil }

    func finish() {
        model.stop()
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

/// One at a time, since they share the app's appearance and notifications.
@MainActor
@Suite(.serialized, .enabled(if: CGDisplayIsAsleep(CGMainDisplayID()) == 0))
struct AutomationTests {
    @Test(arguments: Condition.allCases) func pausesAndResumes(for condition: Condition) async throws {
        let rig = try Rig {
            $0.brightness = .fixed(.dim(depth: 0.5))
            $0.systemBrightness = 0.3
            $0.reactions = [condition: .pause]
        }
        defer { rig.finish() }
        try await rig.settle()
        #expect(rig.isHolding)
        try await rig.change([condition])
        #expect(rig.backlight.released == 0.3)
        try await rig.change([])
        #expect(rig.isHolding)
    }

    @Test(arguments: Condition.allCases) func turnsOffAndBackOn(for condition: Condition) async throws {
        let rig = try Rig {
            $0.brightness = .fixed(.dim(depth: 0.5))
            $0.reactions = [condition: .turnOff]
        }
        defer { rig.finish() }
        try await rig.settle()
        try await rig.change([condition])
        #expect(rig.backlight.released == 0)
        try await rig.change([])
        #expect(rig.isHolding)
    }

    @Test func dimsWithoutDirectWrites() async throws {
        let rig = try Rig(canSetDuty: false) { $0.brightness = .fixed(.dim(depth: 0.5)) }
        defer { rig.finish() }
        try await rig.settle()
        #expect(rig.isHolding)
        rig.model.setLevel(.native(brightness: 0.5))
        try await rig.settle()
        #expect(rig.backlight.released == 0.5)
    }

    @Test func turningOffBeatsPausing() async throws {
        let rig = try Rig {
            $0.brightness = .fixed(.dim(depth: 0.5))
            $0.reactions = [.externalKeyboard: .pause, .lowPowerMode: .turnOff]
        }
        defer { rig.finish() }
        try await rig.change([.externalKeyboard, .lowPowerMode])
        #expect(rig.backlight.released == 0)
        try await rig.change([.externalKeyboard])
        #expect(rig.backlight.released == rig.model.settings.systemBrightness)
    }

    @Test func returnsToABrightnessSetOutsideEmber() async throws {
        let rig = try Rig { $0.reactions = [.externalDisplay: .turnOff] }
        defer { rig.finish() }
        rig.backlight.fade(to: 0.8, milliseconds: 0, commit: true)
        try await rig.change([.externalDisplay])
        #expect(rig.backlight.released == 0)
        try await rig.change([])
        #expect(rig.backlight.released == 0.8)
    }

    @Test func followsDarkMode() async throws {
        let appearance = NSApp.appearance
        defer { NSApp.appearance = appearance }
        NSApp.appearance = NSAppearance(named: .aqua)
        let rig = try Rig { $0.schedule = Schedule(triggers: [.darkMode], brightness: .fixed(.dim(depth: 0.2))) }
        defer { rig.finish() }
        rig.backlight.fade(to: 0.8, milliseconds: 0, commit: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await rig.settle()
        #expect(rig.isHolding && rig.model.level == .dim(depth: 0.2))
        NSApp.appearance = NSAppearance(named: .aqua)
        try await rig.settle()
        #expect(rig.backlight.released == 0.8)
    }

    @Test func followsNightShift() async throws {
        let rig = try Rig { $0.schedule = Schedule(triggers: [.hours, .nightShift], start: 0, end: 0, brightness: .fixed(.dim(depth: 0.2))) }
        defer { rig.finish() }
        try await rig.setNightShift(true)
        #expect(rig.isHolding && rig.model.level == .dim(depth: 0.2) && rig.model.scheduleEnd == nil)
        try await rig.setNightShift(false)
        #expect(rig.backlight.released == 0.5)
    }

    /// From below the macOS minimum to far above it and off, none of which macOS may remember.
    @Test(arguments: LightSource.allCases) func followsTheCurve(source: LightSource) async throws {
        let curve = try #require(LightCurve(positions: [0.1, 0.3, 0.9, 0.5, 0]))
        let rig = try Rig {
            $0.brightness = .following(source)
            $0.systemBrightness = 0.3
            $0.curves = [source: curve]
        }
        defer { rig.finish() }
        try await rig.settle()
        let bright = KeyboardLevel(sliderPosition: 0.9)
        #expect(rig.model.level == bright && rig.backlight.isShowing(bright) && rig.backlight.released == nil)
        rig.light[source] = 0
        try await rig.adapt()
        #expect(rig.model.level == KeyboardLevel(sliderPosition: 0.1) && rig.isHolding)
        // Without a reading, everything stays.
        rig.light[source] = nil
        try await rig.settle()
        #expect(rig.isHolding)
        rig.light[source] = 1
        try await rig.adapt()
        #expect(rig.model.level == .off && rig.backlight.isDark && rig.backlight.released == nil)
        rig.light[source] = 0.5
        try await rig.adapt()
        #expect(rig.backlight.isShowing(bright) && rig.model.isDimming)
        rig.model.setDimming(false)
        try await rig.settle()
        #expect(rig.backlight.released == 0.3)
    }

    /// Switching a lamp on reaches the sensor in stages.
    @Test func followsTheRoomPromptly() async throws {
        let rig = try Rig { $0.brightness = .following(.room) }
        defer { rig.finish() }
        try await rig.settle()
        rig.light[.room] = 0.8
        try await Task.sleep(for: .seconds(0.7))
        rig.light[.room] = 1
        try await Task.sleep(for: .seconds(1.5))
        #expect(rig.model.level == LightCurve.standard(for: .room).level(ofStop: 4))
    }

    @Test func movingTheSliderStopsFollowing() async throws {
        let rig = try Rig { $0.brightness = .following(.screen) }
        defer { rig.finish() }
        rig.model.setLevel(.dim(depth: 0.3))
        rig.light[.screen] = 1
        try await rig.adapt()
        #expect(rig.depth == 0.3 && rig.model.settings.brightness == .fixed(.dim(depth: 0.3)))
    }

    @Test func catchesUpAfterAPause() async throws {
        let rig = try Rig {
            $0.brightness = .following(.room)
            $0.reactions = [.externalDisplay: .pause]
        }
        defer { rig.finish() }
        try await rig.change([.externalDisplay])
        #expect(rig.backlight.released != nil)
        rig.light[.room] = 0
        try await rig.change([])
        #expect(rig.model.level == LightCurve.standard(for: .room).level(ofStop: 0) && rig.isHolding)
    }

    @Test func settingAStopShowsItForAMoment() async throws {
        let rig = try Rig { $0.brightness = .following(.room) }
        defer { rig.finish() }
        try await rig.settle()
        let resting = rig.model.heldDuty
        rig.model.setCurve(.dim(depth: 0), atStop: 0, for: .room)
        try await Task.sleep(for: .seconds(0.7))
        #expect(rig.backlight.duty == 1)
        try await rig.settle()
        #expect(rig.model.heldDuty == resting && rig.isHolding)
        // Not while macOS is in charge.
        rig.model.setLevel(.native(brightness: 0.5))
        rig.model.setCurve(.dim(depth: 0.5), atStop: 0, for: .room)
        try await rig.settle()
        #expect(rig.backlight.released == 0.5)
    }

    @Test func changingLightLeavesIdleKeysDark() async throws {
        let rig = try Rig {
            $0.brightness = .following(.screen)
            $0.idleTimeout = 0.2
        }
        defer { rig.finish() }
        (rig.sinceTyping, rig.sincePointer) = (100, 100)
        try await rig.settle()
        #expect(rig.backlight.isDark)
        rig.light[.screen] = 1
        try await rig.adapt()
        #expect(rig.backlight.isDark)
        (rig.sinceTyping, rig.sincePointer) = (0, 0)
        try await rig.settle()
        #expect(!rig.backlight.isDark && rig.model.level == LightCurve.standard(for: .screen).level(ofStop: 4))
    }

    @Test func scheduleReplacesFollowingAndGivesItBack() async throws {
        let rig = try Rig {
            $0.brightness = .following(.room)
            $0.schedule = Schedule(triggers: [.nightShift, .hours], start: 0, end: 0, brightness: .fixed(.dim(depth: 0.3)))
        }
        defer { rig.finish() }
        try await rig.setNightShift(true)
        rig.light[.room] = 1
        try await rig.adapt()
        #expect(rig.depth == 0.3)
        try await rig.setNightShift(false)
        #expect(rig.model.settings.brightness == .following(.room) && rig.model.level == LightCurve.standard(for: .room).level(ofStop: 4))
    }

    @Test func followsTheHours() async throws {
        let rig = try Rig { _ in }
        defer { rig.finish() }
        let time = Calendar.current.dateComponents([.hour, .minute], from: .now)
        let now = time.hour! * 60 + time.minute!
        let day = 24 * 60
        rig.model.setSchedule(Schedule(
            triggers: [.hours], start: (now + day - 60) % day, end: (now + 60) % day, brightness: .fixed(.dim(depth: 0.2))
        ))
        try await rig.settle()
        #expect(rig.isHolding && rig.model.scheduleEnd != nil)
        rig.model.setSchedule(Schedule(triggers: [.hours], start: (now + 60) % day, end: (now + 120) % day))
        try await rig.settle()
        #expect(rig.backlight.released == 0.5)
    }

    @Test(arguments: [false, true]) func pointerWakesIdleKeys(unlessOnlyTypingDoes onlyTyping: Bool) async throws {
        let rig = try Rig {
            $0.brightness = .fixed(.dim(depth: 0.5))
            $0.idleTimeout = 0.2
            $0.wakesOnlyForTyping = onlyTyping
        }
        defer { rig.finish() }

        // The pointer alone keeps lit keys lit.
        rig.sinceTyping = 100
        try await rig.settle()
        #expect(!rig.backlight.isDark)
        rig.sincePointer = 100
        try await rig.settle()
        #expect(rig.backlight.isDark)
        rig.sincePointer = 0
        try await rig.settle()
        #expect(rig.backlight.isDark == onlyTyping)
        rig.sinceTyping = 0
        try await rig.settle()
        #expect(!rig.backlight.isDark)
    }

    @Test func movingTheSliderLightsIdleKeys() async throws {
        let rig = try Rig {
            $0.brightness = .fixed(.dim(depth: 0.5))
            $0.idleTimeout = 1.5
            $0.wakesOnlyForTyping = true
        }
        defer { rig.finish() }
        (rig.sinceTyping, rig.sincePointer) = (100, 100)
        try await Task.sleep(for: .seconds(2.5))
        #expect(rig.backlight.isDark)
        rig.model.setLevel(.dim(depth: 0.8))
        try await rig.settle()
        #expect(!rig.backlight.isDark)
        try await Task.sleep(for: .seconds(1.5))
        #expect(rig.backlight.isDark)
    }
}
