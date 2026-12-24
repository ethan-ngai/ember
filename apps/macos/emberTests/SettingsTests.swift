import AppKit
import Testing
@testable import ember

struct KeyboardLevelTests {
    @Test func sliderPositionsRoundTrip() {
        for position in [0, 0.05, 0.2, 0.49, 0.5, 0.75, 1] {
            #expect(abs(KeyboardLevel(sliderPosition: position).sliderPosition - position) < 1e-9)
        }
        #expect(KeyboardLevel(sliderPosition: 0.01) == .off)
        #expect(KeyboardLevel(sliderPosition: 0.03) == .dim(depth: 0))
    }

    @Test func steppingVisitsEveryStopInBothDirections() {
        var level = KeyboardLevel.off
        var path = [level]
        while level.stepped(up: true) != level {
            level = level.stepped(up: true)
            path.append(level)
        }
        #expect(path.count == 27)
        #expect(path.last == .native(brightness: 1))
        for expected in path.reversed().dropFirst() {
            level = level.stepped(up: false)
            #expect(level == expected)
        }
    }

    @Test func shortcutStopsAllLookDifferent() {
        let duties = (0..<10).map { DutyScale.duty(forDepth: Double($0) / 10, floorDuty: 54) }
        #expect(duties.first == 1)
        #expect(Set(duties).count == duties.count)
        #expect(DutyScale.duty(forDepth: 1, floorDuty: 54) == 53)
    }
}

struct FineStepTests {
    @Test func everyFineStepChangesTheLight() {
        var level = KeyboardLevel.off, duties: [Int] = []
        while level.stepped(up: true, fine: true).isDim || level == .off {
            level = level.stepped(up: true, fine: true)
            if case .dim(let depth) = level { duties.append(DutyScale.duty(forDepth: depth, floorDuty: 54)) }
        }
        #expect(duties.count == 18 && Set(duties).count == duties.count)
    }
}

struct ScheduleTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    @Test func overnightWindow() {
        let schedule = Schedule(trigger: .hours, start: 22 * 60, end: 7 * 60)
        #expect(schedule.isActive(at: date(1, 23), isDarkMode: false, calendar: calendar))
        #expect(schedule.isActive(at: date(2, 6, 59), isDarkMode: false, calendar: calendar))
        #expect(!schedule.isActive(at: date(2, 7), isDarkMode: false, calendar: calendar))
        #expect(schedule.nextBoundary(after: date(1, 23), calendar: calendar) == date(2, 7))
        #expect(schedule.nextBoundary(after: date(2, 7), calendar: calendar) == date(2, 22))
    }

    @Test func disabledOrEmptyWindowNeverApplies() {
        #expect(!Schedule().isActive(at: date(1, 23), isDarkMode: true, calendar: calendar))
        #expect(!Schedule(trigger: .hours, start: 60, end: 60)
            .isActive(at: date(1, 1), isDarkMode: true, calendar: calendar))
        #expect(Schedule(trigger: .darkMode).isActive(at: date(1, 12), isDarkMode: true))
        #expect(!Schedule(trigger: .darkMode).isActive(at: date(1, 23), isDarkMode: false))
    }
}

struct SettingsStoreTests {
    @Test func savesAndLoads() throws {
        let suite = "ember.tests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        defaults.removePersistentDomain(forName: suite)
        #expect(store.load() == nil)

        var settings = EmberSettings()
        settings.level = .dim(depth: 0.3)
        settings.schedule.trigger = .darkMode
        settings.hotKeys[.toggle] = HotKey(keyCode: 2, modifiers: [.command, .control], label: "D")
        settings.reactions = [.externalKeyboard: .turnOff]
        store.save(settings)
        #expect(store.load() == settings)

        #expect(store.loadFloorDuty() == nil)
        store.saveFloorDuty(54.25)
        #expect(store.loadFloorDuty() == 54.25)
        #expect(store.loadFloorDuty(system: "another Mac") == nil)
    }
}

@MainActor
struct DimmingSwitchTests {
    private func model(_ defaults: UserDefaults) -> AppModel {
        AppModel(backlight: .failure(.noBacklitKeyboard), store: SettingsStore(defaults: defaults))
    }

    @Test func returnsToTheLastLevelOnEachSide() throws {
        let suite = "ember.tests.switch"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = model(defaults)

        model.setDimming(true)
        #expect(model.level == .standardDim)
        model.setLevel(.native(brightness: 0.5))
        model.setLevel(.dim(depth: 0.25))
        model.setDimming(false)
        #expect(model.level == .native(brightness: 0.5))
        model.setDimming(true)
        #expect(model.level == .dim(depth: 0.25))
        model.setLevel(.off)
        model.setDimming(true)
        #expect(model.level == .dim(depth: 0.25))
    }

    @Test func oneCombinationDoesOneThing() throws {
        let suite = "ember.tests.hotkeys"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = model(defaults)
        let hotKey = HotKey(keyCode: 2, modifiers: [.option, .command], label: "D")

        model.setHotKey(hotKey, for: .toggle)
        model.setHotKey(hotKey, for: .dimmer)
        #expect(model.settings.hotKeys == [.dimmer: hotKey])
    }

    /// Fields come and go between versions; the user's brightness must survive that.
    @Test func keepsWhatItCanReadFromOtherVersions() throws {
        let data = Data("""
        {"level": {"dim": {"depth": 0.77}}, "systemBrightness": 0.08, "shortcut": {"isEnabled": false},
         "pause": {"inLowPowerMode": false}, "schedule": {"isEnabled": false, "start": 1320}}
        """.utf8)
        var expected = EmberSettings()
        expected.level = .dim(depth: 0.77)
        expected.systemBrightness = 0.08
        #expect(try JSONDecoder().decode(EmberSettings.self, from: data) == expected)
    }
}

struct HotKeyBindingTests {
    @Test func customShortcutsWorkAlongsideTheBrightnessKeys() {
        let custom = HotKey(keyCode: 126, modifiers: [.control, .command], label: "↑")
        let bindings = HotKeyBinding.all(brightnessKeyModifiers: [.shift], hotKeys: [.brighter: custom])
        let brighter = bindings.filter { $0.action == .brighter && !$0.isFine }.map(\.hotKey)
        #expect(brighter == [custom, .brightnessUp([.shift])])
        #expect(bindings.contains { $0.hotKey == .brightnessDown([.shift]) && $0.action == .dimmer })
        #expect(HotKeyBinding.all(brightnessKeyModifiers: [], hotKeys: [:]).isEmpty)
    }

    @Test func finerStepsLeaveTheDisplaysOwnOnesAlone() {
        #expect(EmberSettings().brightnessKeyModifiers.fineModifier == .shift)
        #expect(Set<ShortcutModifier>([.shift]).fineModifier == .control)
        #expect(Set<ShortcutModifier>([.option]).fineModifier == .control)
        #expect(Set<ShortcutModifier>([.control]).fineModifier == .shift)
        #expect(Set<ShortcutModifier>([.control, .shift]).fineModifier == .option)
        #expect(Set<ShortcutModifier>([.control, .shift, .option]).fineModifier == .command)
        #expect(Set(ShortcutModifier.allCases).fineModifier == nil)
    }

    @Test func recordedCombinationsBeatFinerVariants() {
        let toggle = HotKey.brightnessUp([.shift, .control])
        let bindings = HotKeyBinding.all(brightnessKeyModifiers: [.shift], hotKeys: [.toggle: toggle])
        #expect(bindings.filter { $0.hotKey.isSameCombination(as: toggle) }.map(\.action) == [.toggle])
    }
}

@MainActor
struct BrightnessKeyTests {
    /// As sent by the built-in keyboard of a MacBook Pro.
    private func keyPress(_ code: CGKeyCode, isDown: Bool = true, flags: CGEventFlags) throws -> BrightnessKeyPress? {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown))
        event.flags = flags
        return BrightnessKeyPress(event: event, type: isDown ? .keyDown : .keyUp)
    }

    @Test func readsKeyPresses() throws {
        let up = try #require(try keyPress(113, flags: [.maskShift, .maskSecondaryFn]))
        #expect(up.isDown && up.hotKey == .brightnessUp([.shift]))
        let release = try #require(try keyPress(107, isDown: false, flags: [.maskShift, .maskAlternate]))
        #expect(!release.isDown && release.hotKey == .brightnessDown([.shift, .option]))
        #expect(try keyPress(2, flags: .maskShift) == nil)
    }

    @Test func readsSystemEvents() throws {
        let event = try #require(NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: 0,
            context: nil, subtype: 8, data1: 3 << 16 | 0x0A << 8, data2: -1
        )?.cgEvent)
        let press = try #require(BrightnessKeyPress(event: event, type: BrightnessKeyPress.systemEvent))
        #expect(press.isDown && press.hotKey == .brightnessDown([.control]))
    }
}

@MainActor
struct DiagnosticsTests {
    private func model(_ problem: BacklightProblem) throws -> AppModel {
        let defaults = try #require(UserDefaults(suiteName: "diagnostics-\(UUID())"))
        return AppModel(backlight: .failure(problem), store: SettingsStore(defaults: defaults))
    }

    @Test func nameWhatIsMissing() throws {
        let model = try model(.incompatibleSystem(missing: "KeyboardBrightnessClient"))
        #expect(model.diagnostics.contains("Not compatible, missing KeyboardBrightnessClient"))
    }

    @Test func leaveOutTheUser() throws {
        let model = try model(.noBacklitKeyboard)
        model.start()
        #expect(model.diagnostics.contains("Cannot control the backlight"))
        #expect(!model.diagnostics.contains(NSUserName()))
    }

    @Test func historyKeepsTheLatest() {
        let history = History()
        for index in 0..<100 { history.add("\(index)") }
        #expect(history.entries.count == 30)
        #expect(history.entries.last?.text == "99")
    }
}
