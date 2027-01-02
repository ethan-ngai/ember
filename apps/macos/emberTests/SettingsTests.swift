import AppKit
import Testing
@testable import ember

/// Runs `body` with an empty store and removes what it saved.
private func withTemporaryStore(_ body: (SettingsStore) throws -> Void) throws {
    let suite = "ember.tests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(SettingsStore(defaults: defaults))
}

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
        let schedule = Schedule(triggers: [.hours], start: 22 * 60, end: 7 * 60)
        #expect(!schedule.active(at: date(1, 23), isDarkMode: false, isNightShiftOn: false, calendar: calendar).isEmpty)
        #expect(!schedule.active(at: date(2, 6, 59), isDarkMode: false, isNightShiftOn: false, calendar: calendar).isEmpty)
        #expect(schedule.active(at: date(2, 7), isDarkMode: false, isNightShiftOn: false, calendar: calendar).isEmpty)
        #expect(schedule.nextBoundary(after: date(1, 23), calendar: calendar) == date(2, 7))
        #expect(schedule.nextBoundary(after: date(2, 7), calendar: calendar) == date(2, 22))
    }

    @Test func disabledOrEmptyWindowNeverApplies() {
        #expect(Schedule().active(at: date(1, 23), isDarkMode: true, isNightShiftOn: false, calendar: calendar).isEmpty)
        #expect(Schedule(triggers: [.hours], start: 60, end: 60).active(at: date(1, 1), isDarkMode: true, isNightShiftOn: false, calendar: calendar).isEmpty)
        #expect(!Schedule(triggers: [.darkMode]).active(at: date(1, 12), isDarkMode: true, isNightShiftOn: false).isEmpty)
        #expect(Schedule(triggers: [.darkMode]).active(at: date(1, 23), isDarkMode: false, isNightShiftOn: false).isEmpty)
    }
}

struct LightTests {
    @Test func brighterRoomsHaveMoreLight() {
        let amounts = [0, 0.1, 1, 10, 100, 500, 10_000].map(RoomLight.amount(forLux:))
        #expect(amounts == amounts.sorted() && amounts.first == 0 && amounts.last == 1)
        #expect(RoomLight.amount(forLux: -1) == 0)
    }

    @Test func ignoresSmallAndBriefChangesOfTheRoom() {
        var gate = LightGate()
        let pace = LightSource.room.pace
        var now = 0.0
        func accepts(_ reading: Double, after seconds: Double) -> Bool {
            now += seconds
            return gate.accepts(reading, after: 0.4, pace: pace, now: now)
        }
        for _ in 0..<20 { do { let isAccepted = accepts(0.42, after: 1); #expect(!isAccepted) } }
        for _ in 0..<5 {
            do { let isAccepted = accepts(0.9, after: 0.5); #expect(!isAccepted) }
            do { let isAccepted = accepts(0.9, after: 0.3); #expect(!isAccepted && gate.isWaiting) }
            do { let isAccepted = accepts(0.4, after: 0.1); #expect(!isAccepted && !gate.isWaiting) }
        }
        do { let isAccepted = accepts(0.9, after: 0.5); #expect(!isAccepted) }
        do { let isAccepted = accepts(0.9, after: 0.5); #expect(isAccepted) }
    }

    /// Bright keys by a lamp, hardly any in the dark and none in daylight.
    private let hill = LightCurve(positions: [0.05, 0.1, 0.9, 0.5, 0])!

    @Test func curvesAreSmoothAndNeverOvershoot() {
        let shapes = [
            hill.positions, [0, 0, 0, 0, 0], [0, 1, 0, 1, 0], [0.1, 0.1, 0.9, 0.9, 1], [1, 0.2, 0.15, 0.1, 0],
        ]
        for shape in shapes {
            let curve = LightCurve(positions: shape)!
            for (stop, position) in shape.enumerated() {
                #expect(abs(curve.position(at: Double(stop) / 4) - position) < 1e-9)
            }
            let samples = (0...4000).map { curve.position(at: Double($0) / 4000) }
            for (index, sample) in samples.enumerated() {
                let stop = min(index / 1000, 3)
                let ends = [shape[stop], shape[stop + 1]]
                #expect(sample >= ends.min()! - 1e-9 && sample <= ends.max()! + 1e-9)
            }
            // No corners: the slope changes gradually, also across a stop.
            let slopes = zip(samples, samples.dropFirst()).map { ($1 - $0) * 1000 }
            #expect(zip(slopes, slopes.dropFirst()).allSatisfy { abs($1 - $0) < 0.01 })
        }
    }

    @Test func glidesPastABrightStopWithoutFlashing() {
        var light = FollowedLight(amount: 0, curve: hill)
        light.amount = 1
        var highest = 0.0
        while light.glide(along: hill, by: 0.015) { highest = max(highest, light.position) }
        #expect(light.position == 0 && highest <= 0.05)
    }

    @Test func curvesAreAlwaysComplete() throws {
        #expect(LightCurve(positions: [0.1, 0.2]) == nil)
        #expect(LightCurve(positions: [-1, 0, 0.5, 1, 7])?.positions == [0, 0, 0.5, 1, 1])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LightCurve.self, from: Data("[0.5]".utf8)) }
    }
}

struct SettingsStoreTests {
    @Test(arguments: [("never", []), ("hours", [.hours]), ("darkMode", [.darkMode])] as [(String, Set<Schedule.Trigger>)])
    func keepsTheSingleTriggerOfOlderVersions(name: String, triggers: Set<Schedule.Trigger>) throws {
        let data = Data("""
        {"trigger": "\(name)", "start": 1260, "end": 400, "level": {"dim": {"depth": 0.2}}}
        """.utf8)
        let expected = Schedule(triggers: triggers, start: 1260, end: 400, brightness: .fixed(.dim(depth: 0.2)))
        #expect(try JSONDecoder().decode(Schedule.self, from: data) == expected)
    }


    @Test func savesAndLoads() throws {
        let hill = try #require(LightCurve(positions: [0.05, 0.1, 0.9, 0.5, 0]))
        try withTemporaryStore { store in
            #expect(store.load() == nil)

            var settings = EmberSettings()
            settings.brightness = .following(.room)
            settings.lastDimming = .fixed(depth: 0.3)
            settings.brightnessBeforeSchedule = .following(.screen)
            settings.curves = [.screen: hill]
            settings.schedule.triggers = [.darkMode, .nightShift]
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

    /// Fields come and go between versions; the user's brightness must survive that.
    @Test func keepsWhatItCanReadFromOtherVersions() throws {
        let data = Data("""
        {"level": {"dim": {"depth": 0.77}}, "systemBrightness": 0.08, "lastDepth": 0.6,
         "levelBeforeSchedule": {"off": {}}, "shortcut": {"isEnabled": false},
         "pause": {"inLowPowerMode": false}, "schedule": {"isEnabled": false, "start": 1320}}
        """.utf8)
        var expected = EmberSettings()
        expected.brightness = .fixed(.dim(depth: 0.77))
        expected.lastDimming = .fixed(depth: 0.6)
        expected.brightnessBeforeSchedule = .fixed(.off)
        expected.systemBrightness = 0.08
        #expect(try JSONDecoder().decode(EmberSettings.self, from: data) == expected)
    }
}

@MainActor
struct DimmingSwitchTests {
    @Test func returnsToTheLastLevelOnEachSide() throws {
        try withTemporaryStore { store in
            let model = AppModel(backlight: .failure(.noBacklitKeyboard), store: store)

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
            model.setBrightness(.following(.room))
            model.setDimming(false)
            #expect(model.settings.brightness == .fixed(.native(brightness: 0.5)))
            model.setDimming(true)
            #expect(model.settings.brightness == .following(.room))
        }
    }

    @Test func oneCombinationDoesOneThing() throws {
        try withTemporaryStore { store in
            let model = AppModel(backlight: .failure(.noBacklitKeyboard), store: store)
            let hotKey = HotKey(keyCode: 2, modifiers: [.option, .command], label: "D")

            model.setHotKey(hotKey, for: .toggle)
            model.setHotKey(hotKey, for: .dimmer)
            #expect(model.settings.hotKeys == [.dimmer: hotKey])
        }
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
    @Test func nameWhatIsMissing() throws {
        try withTemporaryStore { store in
            let problem = BacklightProblem.incompatibleSystem(missing: "KeyboardBrightnessClient")
            let model = AppModel(backlight: .failure(problem), store: store)
            #expect(model.diagnostics.contains("Not compatible, missing KeyboardBrightnessClient"))
        }
    }

    @Test func leaveOutTheUser() throws {
        try withTemporaryStore { store in
            let model = AppModel(backlight: .failure(.noBacklitKeyboard), store: store)
            model.start()
            #expect(model.diagnostics.contains("Cannot control the backlight"))
            #expect(!model.diagnostics.contains(NSUserName()))
        }
    }

    @Test func historyKeepsTheLatest() {
        let history = History()
        for index in 0..<100 { history.add("\(index)") }
        #expect(history.entries.count == 30)
        #expect(history.entries.last?.text == "99")
    }
}
