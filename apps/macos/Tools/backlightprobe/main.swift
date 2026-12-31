import Foundation

/// Runs one of Ember's `LevelHolder`s against the real keyboard and records every change of the LED duty.
/// Quit Ember first. Build and usage: see CONTRIBUTING.md.

setvbuf(stdout, nil, _IOLBF, 0)
let backlight = try SystemKeyboardBacklight()

func now() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
let launch = now()
let usesFades = CommandLine.arguments.contains("--fades") || !backlight.canSetDuty
let arguments = CommandLine.arguments.dropFirst().filter { $0 != "--fades" }

guard let seconds = arguments.first.flatMap(Double.init) else {
    print("usage: backlightprobe [--fades] <seconds> [duty ...]   (no duties: watch without writing)")
    exit(2)
}
let duties = arguments.dropFirst().compactMap(Int.init)

/// Samples the register every millisecond while `body` runs the show.
func record(for seconds: Double, target: Int?, _ body: (TimeInterval) -> Void) {
    let end = now() + seconds
    var last: (duty: Int, since: TimeInterval)?
    var settled: TimeInterval?
    var changes = 0
    var held: [Int: Double] = [:]
    while now() < end {
        body(now())
        let time = now()
        let duty = backlight.duty ?? -1
        if duty != last?.duty {
            if settled != nil {
                changes += 1
                print(String(format: "  %8.3f s  duty %d", time - launch, duty))
            } else if target == nil {
                print(String(format: "  %8.3f s  duty %d", time - launch, duty))
            }
            if duty == target, settled == nil { settled = time }
            if let last { held[last.duty, default: 0] += time - last.since }
            last = (duty, time)
        }
        usleep(1000)
    }
    if let last { held[last.duty, default: 0] += now() - last.since }
    guard let target else { return }
    let share = held[target, default: 0] / seconds * 100
    let arrival = settled.map { String(format: "%.0f ms", ($0 - (end - seconds)) * 1000) } ?? "never"
    print(String(format: "duty %2d: reached in %@, %d changes after, %.2f%% on target", target, arrival, changes, share))
}

guard !duties.isEmpty else {
    record(for: seconds, target: nil) { _ in }
    exit(0)
}

let original = backlight.brightness ?? 0
backlight.setIdleDimmingSuspended(true)
var measured: Double?
while measured == nil { measured = MacOSFloor.measureDuty(of: backlight) }
let floorDuty = measured!
print(String(format: "floor duty %.2f, ", floorDuty) + (usesFades ? "fades" : "direct writes"))

var holder: any LevelHolder = usesFades
    ? DutyHolder(backlight: backlight, floorDuty: floorDuty, target: duties[0], now: now())
    : DirectHolder(backlight: backlight, floorDuty: Int(floorDuty.rounded()), target: duties[0], now: now())
var wake = now()
for duty in duties {
    holder.retarget(duty, now: now())
    wake = now()
    record(for: seconds, target: duty) { time in
        guard time >= wake else { return }
        switch holder.tick(now: time) {
        case .wake(let date): wake = date
        case .overridden(let brightness): fatalError("Overridden by another writer: \(brightness)")
        }
    }
}

holder.handOver(to: original, milliseconds: 200, commit: true)
backlight.setIdleDimmingSuspended(false)
usleep(400_000)
print("restored brightness \(original), duty \(backlight.duty ?? -1)")
