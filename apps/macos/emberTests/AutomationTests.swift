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
            secondsSinceInput: { [unowned self] in $0 == .typing ? sinceTyping : min(sinceTyping, sincePointer) }
        )
        model.start()
    }

    /// Any observed notification makes Ember look at all conditions again.
    func change(_ conditions: Set<Condition>) async throws {
        met = conditions
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        try await settle()
    }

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
            $0.level = .dim(depth: 0.5)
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
            $0.level = .dim(depth: 0.5)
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
        let rig = try Rig(canSetDuty: false) { $0.level = .dim(depth: 0.5) }
        defer { rig.finish() }
        try await rig.settle()
        #expect(rig.isHolding)
        rig.model.setLevel(.native(brightness: 0.5))
        try await rig.settle()
        #expect(rig.backlight.released == 0.5)
    }

    @Test func turningOffBeatsPausing() async throws {
        let rig = try Rig {
            $0.level = .dim(depth: 0.5)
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
        let rig = try Rig { $0.schedule = Schedule(trigger: .darkMode, level: .dim(depth: 0.2)) }
        defer { rig.finish() }
        rig.backlight.fade(to: 0.8, milliseconds: 0, commit: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        try await rig.settle()
        #expect(rig.isHolding && rig.model.level == .dim(depth: 0.2))
        NSApp.appearance = NSAppearance(named: .aqua)
        try await rig.settle()
        #expect(rig.backlight.released == 0.8)
    }

    @Test func followsTheHours() async throws {
        let rig = try Rig { _ in }
        defer { rig.finish() }
        let time = Calendar.current.dateComponents([.hour, .minute], from: .now)
        let now = time.hour! * 60 + time.minute!
        let day = 24 * 60
        rig.model.setSchedule(Schedule(
            trigger: .hours, start: (now + day - 60) % day, end: (now + 60) % day, level: .dim(depth: 0.2)
        ))
        try await rig.settle()
        #expect(rig.isHolding && rig.model.scheduleEnd != nil)
        rig.model.setSchedule(Schedule(trigger: .hours, start: (now + 60) % day, end: (now + 120) % day))
        try await rig.settle()
        #expect(rig.backlight.released == 0.5)
    }

    @Test(arguments: [false, true]) func pointerWakesIdleKeys(unlessOnlyTypingDoes onlyTyping: Bool) async throws {
        let rig = try Rig {
            $0.level = .dim(depth: 0.5)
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
            $0.level = .dim(depth: 0.5)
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
