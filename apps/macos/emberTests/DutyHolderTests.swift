import Foundation
import Testing
@testable import ember

struct DutyHolderTests {
    /// Runs a holder against the simulated daemon, with timers that fire late.
    private struct Rig {
        let backlight: SimulatedBacklight
        var holder: DutyHolder
        var wake: TimeInterval
        var maximumLateness = 0.005
        var random = SeededGenerator(state: 7)

        init(brightness: Double = 0.5, target: Int) {
            backlight = SimulatedBacklight(brightness: brightness)
            holder = DutyHolder(
                backlight: backlight, floorDuty: SimulatedBacklight.floorLevel - 0.05, target: target, now: backlight.now
            )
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
    func holdsWithoutAnyChangeInDuty(target: Int) {
        var rig = Rig(target: target)
        rig.run(for: 1)
        let writes = rig.backlight.writes
        #expect(rig.run(for: 600).duties == [target])
        #expect(rig.backlight.writes - writes < 1200, "should write at most twice a second")
    }

    @Test(arguments: [1, 2, 5, 14, 27, 40, 53])
    func toleratesTimersHalfASecondLate(target: Int) {
        var rig = Rig(target: target)
        rig.run(for: 1.5)
        rig.maximumLateness = 0.4
        #expect(rig.run(for: 600).duties == [target])
    }

    @Test func dimsEvenlyToTheEye() {
        var rig = Rig(brightness: 0.001, target: 1)
        var times: [Double] = []
        for duty in [27, 13, 7, 3, 1] {
            while rig.backlight.duty! > duty { rig.run(for: 0.001) }
            times.append(rig.backlight.now)
        }
        // Each halving takes about as long as the one before.
        #expect(zip(times.dropFirst(), times).allSatisfy { (0.05...0.2).contains($0 - $1) })
    }

    @Test func startsFromOff() {
        var rig = Rig(brightness: 0, target: 3)
        #expect(rig.run(for: 0.6).duties.max()! <= 4)
        #expect(rig.run(for: 10).duties == [3])
    }

    @Test func movesDirectlyBetweenLevels() {
        var rig = Rig(target: 30)
        rig.run(for: 2)
        for (from, to) in [(30, 10), (10, 9), (9, 45), (45, 46), (46, 1), (1, 2)] {
            rig.retarget(to)
            let range = min(from, to) - 1...max(from, to) + 1
            #expect(rig.run(for: 1).duties.allSatisfy(range.contains), "\(from) to \(to)")
            #expect(rig.run(for: 5).duties == [to])
        }
    }

    @Test func followsADraggedSlider() {
        var rig = Rig(target: 53)
        rig.run(for: 1)
        for duty in stride(from: 52, through: 2, by: -1) {
            rig.retarget(duty)
            rig.run(for: 0.016)
        }
        rig.run(for: 0.8)
        #expect(rig.run(for: 5).duties == [2])
    }

    @Test func returnsAfterTheBacklightWasBlanked() {
        var rig = Rig(target: 8)
        rig.run(for: 3.3)
        rig.backlight.isBlanked = true
        #expect(rig.run(for: 60).overriddenBy == nil)
        rig.backlight.isBlanked = false
        #expect(rig.run(for: 5).overriddenBy == nil)
        #expect(rig.run(for: 5).duties == [8])
    }

    @Test func yieldsWhenSomethingElseSetsTheBrightness() {
        var rig = Rig(target: 8)
        rig.run(for: 3)
        rig.backlight.fade(to: 0.75, milliseconds: 250, commit: true)
        #expect(rig.run(for: 2).overriddenBy == 0.75)
    }

    @Test func recoversFromAStalledProcess() {
        var rig = Rig(target: 40)
        rig.run(for: 2)
        rig.backlight.advance(to: rig.backlight.now + 15)
        rig.run(for: 1)
        #expect(rig.run(for: 10).duties == [40])
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}
