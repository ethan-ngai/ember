import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import ObjectiveC

/// CoreBrightness keyboard-backlight measurement harness.
///
/// Replicates `SubMinimumEngine` write patterns while sampling live PWM duty and backlight targets.
/// Quit Ember before running; concurrent writers invalidate captures.
///
/// Usage:
///   strobeprobe sample <seconds>                          Sample only (no writes).
///   strobeprobe fade <anchor> <fadeSpeed> <seconds>       One anchor + off fade, sampled.
///   strobeprobe strobe|strobewd <cycleMs> <holdMs> <fadeSpeed> <seconds> [anchor]
///                                                          Engine-equivalent strobe (wd adds watchdog cuts).
///   strobeprobe servo <targetDuty> <rampMs> <seconds>     Duty-servo hold, sampled.
/// Output: CSV on stdout. Rows: `P,<t_ms>,<high>,<low>,<enabled>`, `S,<t_ms>,<brightness>,<backlight>`,
/// and `E,<t_ms>,<label>,<value>`.
final class CoreBrightnessProbe {
    private typealias CopyIDs = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
    private typealias ReadFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias WriteFn = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool

    private let client: AnyObject
    private let keyboardID: UInt64
    private let readBrightnessFn: ReadFn
    private let readBacklightFn: ReadFn
    private let writeFn: WriteFn
    private typealias BoolForKeyboardFn = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool
    private typealias QueryFn = @convention(c) (AnyObject, Selector, UInt64) -> Bool

    private let brightnessSel = NSSelectorFromString("brightnessForKeyboard:")
    private let backlightSel = NSSelectorFromString("backlightLevelForKeyboard:")
    private let writeSel = NSSelectorFromString("setBrightness:fadeSpeed:commit:forKeyboard:")
    private let suspendDimSel = NSSelectorFromString("suspendIdleDimming:forKeyboard:")
    private let autoBrightnessSel = NSSelectorFromString("enableAutoBrightness:forKeyboard:")
    private let autoBrightnessQuerySel = NSSelectorFromString("isAutoBrightnessEnabledForKeyboard:")

    init?() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let clientClass = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
              let copyIDs: CopyIDs = Self.function(named: "copyKeyboardBacklightIDs", on: clientClass),
              let readBrightness: ReadFn = Self.function(named: "brightnessForKeyboard:", on: clientClass),
              let readBacklight: ReadFn = Self.function(named: "backlightLevelForKeyboard:", on: clientClass),
              let write: WriteFn = Self.function(named: "setBrightness:fadeSpeed:commit:forKeyboard:", on: clientClass) else {
            return nil
        }

        let instance = clientClass.init()
        guard let ids = copyIDs(instance, NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? NSArray,
              let first = (ids.firstObject as? NSNumber)?.uint64Value else {
            return nil
        }

        client = instance
        keyboardID = first
        readBrightnessFn = readBrightness
        readBacklightFn = readBacklight
        writeFn = write
    }

    func brightness() -> Float {
        readBrightnessFn(client, brightnessSel, keyboardID)
    }

    func backlight() -> Float {
        readBacklightFn(client, backlightSel, keyboardID)
    }

    @discardableResult
    func write(_ value: Float, fadeSpeed: Int32) -> Bool {
        writeFn(client, writeSel, value, fadeSpeed, true, keyboardID)
    }

    /// Suspends or resumes system idle dim.
    @discardableResult
    func suspendIdleDimming(_ suspend: Bool) -> Bool {
        guard let method = class_getInstanceMethod(type(of: client) as! NSObject.Type, suspendDimSel) else { return false }
        let fn = unsafeBitCast(method_getImplementation(method), to: BoolForKeyboardFn.self)
        return fn(client, suspendDimSel, suspend, keyboardID)
    }

    /// Enables or disables ambient-light auto-brightness.
    @discardableResult
    func setAutoBrightness(_ enabled: Bool) -> Bool {
        guard let method = class_getInstanceMethod(type(of: client) as! NSObject.Type, autoBrightnessSel) else { return false }
        let fn = unsafeBitCast(method_getImplementation(method), to: BoolForKeyboardFn.self)
        return fn(client, autoBrightnessSel, enabled, keyboardID)
    }

    func isAutoBrightnessEnabled() -> Bool {
        guard let method = class_getInstanceMethod(type(of: client) as! NSObject.Type, autoBrightnessQuerySel) else { return false }
        let fn = unsafeBitCast(method_getImplementation(method), to: QueryFn.self)
        return fn(client, autoBrightnessQuerySel, keyboardID)
    }

    private static func function<T>(named name: String, on clientClass: NSObject.Type) -> T? {
        guard let method = class_getInstanceMethod(clientClass, NSSelectorFromString(name)) else {
            return nil
        }
        return unsafeBitCast(method_getImplementation(method), to: T.self)
    }
}

/// Reads live `kbd-backlight` PWM duty registers from the IORegistry.
final class PWMProbe {
    private let entry: io_registry_entry_t
    private let highKey = "high-period" as CFString
    private let lowKey = "low-period" as CFString

    init?() {
        let matching = IOServiceMatching("AppleARMPWMDevice")
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var found: io_registry_entry_t = 0
        while case let service = IOIteratorNext(iterator), service != 0 {
            var nameBuffer = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(service, &nameBuffer)
            if String(cString: nameBuffer) == "kbd-backlight" {
                found = service
                break
            }
            IOObjectRelease(service)
        }
        guard found != 0 else {
            return nil
        }
        entry = found
    }

    /// Returns PWM tick counts plus the output-enable gate.
    func duty() -> (high: Int, low: Int, enabled: Int)? {
        guard let high = IORegistryEntryCreateCFProperty(entry, highKey, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int,
              let low = IORegistryEntryCreateCFProperty(entry, lowKey, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int else {
            return nil
        }
        let enabled = (IORegistryEntryCreateCFProperty(entry, "enabled" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) ?? false
        return (high, low, enabled ? 1 : 0)
    }
}

/// Monotonic milliseconds since process start.
let processStart = mach_absolute_time()
let timebase: mach_timebase_info_data_t = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return info
}()

func nowMs() -> Double {
    let ticks = mach_absolute_time() - processStart
    return Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000
}

func waitUntilMs(_ deadlineMs: Double) {
    let deadlineTicks = processStart + UInt64(deadlineMs * 1_000_000) * UInt64(timebase.denom) / UInt64(timebase.numer)
    mach_wait_until(deadlineTicks)
}

/// Thread-safe event log printed after capture.
final class Log {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    func dump() {
        lock.lock()
        for line in lines.sorted(by: { (Double($0.split(separator: ",")[1]) ?? 0) < (Double($1.split(separator: ",")[1]) ?? 0) }) {
            print(line)
        }
        lock.unlock()
    }
}

guard let probe = CoreBrightnessProbe() else {
    fputs("CoreBrightness keyboard client unavailable.\n", stderr)
    exit(1)
}

let log = Log()
var stopSampling = false
let stopLock = NSLock()

let pwmProbe = PWMProbe()

/// Samples PWM duty and CoreBrightness targets on a dedicated thread.
func startSampler() -> Thread {
    let thread = Thread {
        var lastPWM: (high: Int, low: Int, enabled: Int)? = nil
        var lastTargets: (Float, Float)? = nil
        while true {
            stopLock.lock()
            let done = stopSampling
            stopLock.unlock()
            if done { break }

            let t = nowMs()
            if let pwm = pwmProbe?.duty(), lastPWM == nil || lastPWM! != pwm {
                log.add("P,\(String(format: "%.3f", t)),\(pwm.high),\(pwm.low),\(pwm.enabled)")
                lastPWM = pwm
            }
            let b = probe.brightness()
            let l = probe.backlight()
            if lastTargets == nil || lastTargets! != (b, l) {
                log.add("S,\(String(format: "%.3f", t)),\(b),\(l)")
                lastTargets = (b, l)
            }
        }
    }
    thread.qualityOfService = .userInteractive
    thread.start()
    return thread
}

func stopSampler(_ thread: Thread) {
    stopLock.lock()
    stopSampling = true
    stopLock.unlock()
    while !thread.isFinished {
        usleep(2_000)
    }
}

let args = CommandLine.arguments
let command = args.count > 1 ? args[1] : "help"

switch command {
case "sample":
    let seconds = args.count > 2 ? (Double(args[2]) ?? 2) : 2
    let sampler = startSampler()
    waitUntilMs(nowMs() + seconds * 1_000)
    stopSampler(sampler)
    log.dump()

case "fade":
    guard args.count >= 5, let anchor = Float(args[2]), let fadeSpeed = Int32(args[3]), let seconds = Double(args[4]) else {
        fputs("usage: strobeprobe fade <anchor> <fadeSpeed> <seconds>\n", stderr)
        exit(2)
    }
    // Same claim as strobe: an idle-dimmed backlight silently ignores writes.
    var assertionID = IOPMAssertionID(0)
    IOPMAssertionDeclareUserActivity("strobeprobe" as CFString, kIOPMUserActiveLocal, &assertionID)
    let hadAutoBrightness = probe.isAutoBrightnessEnabled()
    probe.suspendIdleDimming(true)
    probe.setAutoBrightness(false)
    defer {
        probe.suspendIdleDimming(false)
        probe.setAutoBrightness(hadAutoBrightness)
    }
    let sampler = startSampler()
    waitUntilMs(200)
    log.add("E,\(String(format: "%.3f", nowMs())),anchor,\(anchor)")
    probe.write(anchor, fadeSpeed: fadeSpeed)
    waitUntilMs(700)
    log.add("E,\(String(format: "%.3f", nowMs())),off,0")
    probe.write(0, fadeSpeed: fadeSpeed)
    waitUntilMs(700 + seconds * 1_000)
    stopSampler(sampler)
    log.dump()

case "strobe", "strobewd":
    guard args.count >= 6, let cycleMs = Double(args[2]), let holdMs = Double(args[3]),
          let fadeSpeed = Int32(args[4]), let seconds = Double(args[5]) else {
        fputs("usage: strobeprobe strobe|strobewd <cycleMs> <holdMs> <fadeSpeed> <seconds> [anchor]\n", stderr)
        exit(2)
    }
    let anchor = args.count > 6 ? (Float(args[6]) ?? Float(1.0 / 16.0)) : Float(1.0 / 16.0)
    let watchdog = command == "strobewd"

    // Claim the backlight: idle dim and ambient auto-brightness both write over the strobe, and an
    // already-dimmed backlight ignores writes until user activity lifts it.
    var assertionID = IOPMAssertionID(0)
    IOPMAssertionDeclareUserActivity("strobeprobe" as CFString, kIOPMUserActiveLocal, &assertionID)
    let hadAutoBrightness = probe.isAutoBrightnessEnabled()
    log.add("E,\(String(format: "%.3f", nowMs())),autoBrightnessWas,\(hadAutoBrightness)")
    probe.suspendIdleDimming(true)
    probe.setAutoBrightness(false)
    defer {
        probe.suspendIdleDimming(false)
        probe.setAutoBrightness(hadAutoBrightness)
    }

    let sampler = startSampler()
    let strober = Thread {
        // Mirrors SubMinimumEngine: absolute grid, anchor write, precise hold from write-return, off fade.
        let gridStart = nowMs() + 100
        var cycle = 0
        while nowMs() < gridStart + seconds * 1_000 {
            waitUntilMs(gridStart + Double(cycle) * cycleMs)
            let cycleStart = nowMs()
            log.add("E,\(String(format: "%.3f", cycleStart)),anchor,\(anchor)")
            probe.write(anchor, fadeSpeed: fadeSpeed)
            waitUntilMs(nowMs() + holdMs)
            log.add("E,\(String(format: "%.3f", nowMs())),off,0")
            probe.write(0, fadeSpeed: fadeSpeed)

            // Watchdog: backlightd's animation timer occasionally beats the queued off command and
            // renders a full-target frame; reading the duty register catches that and cuts it short.
            if watchdog {
                for checkpointMs in [4.0, 9.0, 15.0, 22.0, 30.0, 38.0] where checkpointMs < cycleMs {
                    waitUntilMs(cycleStart + checkpointMs)
                    if let pwm = pwmProbe?.duty(), pwm.enabled == 1, pwm.high >= 2 {
                        log.add("E,\(String(format: "%.3f", nowMs())),cut,\(pwm.high)")
                        probe.write(0, fadeSpeed: 0)
                        break
                    }
                }
            }
            cycle += 1
        }
        probe.write(0, fadeSpeed: 0)
    }
    strober.qualityOfService = .userInteractive
    strober.start()
    while !strober.isFinished {
        usleep(10_000)
    }
    stopSampler(sampler)
    log.dump()

case "servo":
    // Hold a steady sub-minimum PWM duty by steering backlightd's slow fade animation around the
    // setpoint: read the live duty register, retarget up (anchor) or down (0) only on crossings.
    guard args.count >= 5, let targetDuty = Int(args[2]), let rampMs = Int32(args[3]), let seconds = Double(args[4]) else {
        fputs("usage: strobeprobe servo <targetDuty> <rampMs> <seconds>\n", stderr)
        exit(2)
    }

    var assertionID2 = IOPMAssertionID(0)
    IOPMAssertionDeclareUserActivity("strobeprobe" as CFString, kIOPMUserActiveLocal, &assertionID2)
    let hadAutoBrightness2 = probe.isAutoBrightnessEnabled()
    probe.suspendIdleDimming(true)
    probe.setAutoBrightness(false)
    defer {
        probe.suspendIdleDimming(false)
        probe.setAutoBrightness(hadAutoBrightness2)
    }

    let sampler = startSampler()
    let servo = Thread {
        let deadline = nowMs() + 200 + seconds * 1_000
        var headingUp = true
        log.add("E,\(String(format: "%.3f", nowMs())),up,start")
        probe.write(Float(1.0 / 16.0), fadeSpeed: rampMs)
        var writes = 0

        while nowMs() < deadline {
            waitUntilMs(nowMs() + 8)
            guard let pwm = pwmProbe?.duty() else { continue }
            let duty = pwm.enabled == 1 ? pwm.high : 0

            if headingUp, duty >= targetDuty {
                headingUp = false
                writes += 1
                log.add("E,\(String(format: "%.3f", nowMs())),down,\(duty)")
                probe.write(0, fadeSpeed: rampMs)
            } else if !headingUp, duty <= max(targetDuty - 2, 1) {
                headingUp = true
                writes += 1
                log.add("E,\(String(format: "%.3f", nowMs())),up,\(duty)")
                probe.write(Float(1.0 / 16.0), fadeSpeed: rampMs)
            }
        }
        log.add("E,\(String(format: "%.3f", nowMs())),writes,\(writes)")
        probe.write(0, fadeSpeed: 0)
    }
    servo.qualityOfService = .userInteractive
    servo.start()
    while !servo.isFinished {
        usleep(10_000)
    }
    stopSampler(sampler)
    log.dump()

default:
    print("usage: strobeprobe sample|fade|strobe|servo ...")
}
