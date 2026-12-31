import Foundation
import Testing
@testable import ember

/// What every way of holding a level has to do, and what only `DutyHolder` or `DirectHolder` does.
struct LevelHolderTests {
    enum Method: CaseIterable { case direct, fades }

    /// Runs a holder against the simulated daemon, with timers that fire late.
    private struct Rig {
        let backlight: SimulatedBacklight
        var holder: any LevelHolder
        var wake: TimeInterval
        var maximumLateness = 0.005
        var random = SeededGenerator(state: 7)

        init(_ method: Method, brightness: Double = 0.5, target: Int) {
            backlight = SimulatedBacklight(brightness: brightness)
            holder = switch method {
            case .direct:
                DirectHolder(
                    backlight: backlight, floorDuty: SimulatedBacklight.floorDuty, target: target, now: backlight.now
                )
            case .fades:
                DutyHolder(
                    backlight: backlight, floorDuty: SimulatedBacklight.floorLevel - 0.05, target: target,
                    now: backlight.now
                )
            }
            wake = backlight.now
        }

        /// Returns every duty shown, sampled each millisecond, or stops at an override.
        @discardableResult
        mutating func run(for seconds: Double) -> (duties: Set<Int>, overriddenBy: Double?) {
            let end = backlight.now + seconds
            var duties: Set<Int> = []
            while backlight.now < end {
                if backlight.now >= wake {
                    switch holder.tick(now: backlight.now) {
                    case .wake(let date): wake = date + .random(in: 0...maximumLateness, using: &random)
                    case .overridden(let brightness): return (duties, brightness)
                    }
                }
                if let brightness = holder.overridingBrightness(now: backlight.now) { return (duties, brightness) }
                backlight.advance(to: backlight.now + 0.001)
                duties.insert(backlight.duty ?? -1)
            }
            return (duties, nil)
        }

        mutating func retarget(_ duty: Int) {
            holder.retarget(duty, now: backlight.now)
            wake = backlight.now
        }
    }

    @Test(arguments: 1..<SimulatedBacklight.floorDuty)
    func fadesHoldWithoutAnyChangeInDuty(target: Int) {
        var rig = Rig(.fades, target: target)
        rig.run(for: 1)
        let writes = rig.backlight.writes
        #expect(rig.run(for: 600).duties == [target])
        #expect(rig.backlight.writes - writes < 1200, "should write at most twice a second")
    }

    @Test(arguments: Method.allCases) func glidesThroughTheFloorWithoutStalling(method: Method) {
        var rig = Rig(method, target: 53)
        for target in stride(from: 53, to: 3, by: -2) {
            rig.retarget(target)
            rig.run(for: 0.05)
        }
        #expect(rig.backlight.duty! < 10)
    }

    @Test(arguments: Method.allCases, [1, 2, 5, 14, 27, 40, 53])
    func toleratesTimersHalfASecondLate(method: Method, target: Int) {
        var rig = Rig(method, target: target)
        rig.run(for: 1.5)
        rig.maximumLateness = 0.4
        #expect(rig.run(for: 600).duties == [target])
    }

    @Test(arguments: Method.allCases) func dimsEvenlyToTheEye(method: Method) {
        var rig = Rig(method, brightness: 0.001, target: 1)
        var times: [Double] = []
        for duty in [27, 13, 7, 3, 1] {
            while rig.backlight.duty! > duty { rig.run(for: 0.001) }
            times.append(rig.backlight.now)
        }
        // Each halving takes about as long as the one before.
        #expect(zip(times.dropFirst(), times).allSatisfy { (0.05...0.2).contains($0 - $1) })
    }

    @Test(arguments: Method.allCases) func startsFromOff(method: Method) {
        var rig = Rig(method, brightness: 0, target: 3)
        // Parking the daemon lights the floor for a moment too short to see.
        rig.run(for: 0.02)
        #expect(rig.run(for: 0.6).duties.max()! <= 4)
        #expect(rig.run(for: 10).duties == [3])
    }

    @Test(arguments: Method.allCases) func movesDirectlyBetweenLevels(method: Method) {
        var rig = Rig(method, target: 30)
        rig.run(for: 2)
        for (from, to) in [(30, 10), (10, 9), (9, 45), (45, 46), (46, 1), (1, 2)] {
            rig.retarget(to)
            let range = min(from, to) - 1...max(from, to) + 1
            #expect(rig.run(for: 1).duties.allSatisfy(range.contains), "\(from) to \(to)")
            #expect(rig.run(for: 5).duties == [to])
        }
    }

    @Test(arguments: Method.allCases) func followsADraggedSlider(method: Method) {
        var rig = Rig(method, target: 53)
        rig.run(for: 1)
        for duty in stride(from: 52, through: 2, by: -1) {
            rig.retarget(duty)
            rig.run(for: 0.016)
        }
        rig.run(for: 0.8)
        #expect(rig.run(for: 5).duties == [2])
    }

    @Test(arguments: Method.allCases) func returnsAfterTheBacklightWasBlanked(method: Method) {
        var rig = Rig(method, target: 8)
        rig.run(for: 3.3)
        rig.backlight.isBlanked = true
        #expect(rig.run(for: 60).overriddenBy == nil)
        rig.backlight.isBlanked = false
        #expect(rig.run(for: 5).overriddenBy == nil)
        #expect(rig.run(for: 5).duties == [8])
    }

    @Test(arguments: Method.allCases) func yieldsWhenSomethingElseSetsTheBrightness(method: Method) {
        var rig = Rig(method, target: 8)
        rig.run(for: 3)
        rig.backlight.fade(to: 0.75, milliseconds: 250, commit: true)
        #expect(rig.run(for: 2).overriddenBy == 0.75)
    }

    @Test(arguments: Method.allCases) func recoversFromAStalledProcess(method: Method) {
        var rig = Rig(method, target: 40)
        rig.run(for: 2)
        rig.backlight.advance(to: rig.backlight.now + 15)
        rig.run(for: 1)
        #expect(rig.run(for: 10).duties == [40])
    }

    // MARK: - Direct

    @Test(arguments: 1..<SimulatedBacklight.floorDuty)
    func directHoldsNeedNoWrites(target: Int) {
        var rig = Rig(.direct, target: target)
        rig.run(for: 1)
        let writes = rig.backlight.writes
        #expect(rig.run(for: 600).duties == [target])
        #expect(rig.backlight.writes == writes)
    }

    @Test func directNeverLightsBlankedKeys() {
        var rig = Rig(.direct, target: 8)
        rig.run(for: 1)
        rig.backlight.isBlanked = true
        rig.run(for: 0.01)
        #expect(rig.run(for: 60).duties == [0])
        rig.holder.handOver(to: 0.5, milliseconds: 150, commit: false)
        #expect(rig.backlight.duty == 0)
    }

    @Test func directTakesBackAnUnannouncedChange() {
        var rig = Rig(.direct, target: 8)
        rig.run(for: 1)
        rig.backlight.setDuty(200)
        #expect(rig.run(for: 3).overriddenBy == nil)
        #expect(rig.run(for: 5).duties == [8])
    }

    /// The daemon continues from the floor, or from off, so the keys have to be there.
    @Test(arguments: [(0.5, SimulatedBacklight.floorDuty), (0, 1)])
    func directHandsOverWhereTheDaemonStarts(brightness: Double, duty: Int) {
        var rig = Rig(.direct, target: 8)
        rig.run(for: 1)
        rig.holder.handOver(to: brightness, milliseconds: 150, commit: true)
        #expect(rig.backlight.duty == duty)
        rig.backlight.advance(to: rig.backlight.now + 0.2)
        #expect(rig.backlight.duty == Int(brightness * 960))
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}
