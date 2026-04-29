import AppKit
import Foundation

/// Synthetic media-key events provide a practical fallback when private keyboard brightness APIs are unavailable.
final class SyntheticKeyBackend: KeyboardBrightnessBackend {
    private enum KeyType {
        static let illuminationDown = 22
        static let illuminationUp = 21
        static let illuminationToggle = 23
    }

    /// Synthetic events cannot query hardware state, so callers should treat this backend as write-only.
    func getBrightness() throws -> Double {
        throw KeyboardBrightnessError.unavailable("Synthetic keyboard events cannot read keyboard brightness.")
    }

    /// Setting through key events approximates absolute values by first walking down to off, then stepping upward.
    func setBrightness(_ value: Double) throws {
        let clamped = min(max(value, 0), 1)
        try turnOff()

        let steps = Int((clamped * 16).rounded())
        guard steps > 0 else {
            return
        }

        for _ in 0..<steps {
            try stepUp()
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    /// One hardware step is enough for the engine's correction phase without assuming an exact brightness scale.
    func stepUp() throws {
        try postSystemDefinedKey(KeyType.illuminationUp)
    }

    /// Down events trigger the native fade path that the sub-minimum engine intentionally interrupts.
    func stepDown() throws {
        try postSystemDefinedKey(KeyType.illuminationDown)
    }

    /// Repeating down events is the most compatible way to reach off across keyboards with different step counts.
    func turnOff() throws {
        for _ in 0..<18 {
            try stepDown()
            Thread.sleep(forTimeInterval: 0.015)
        }
    }

    /// Posting paired key down/up system events mirrors how macOS emits brightness media keys.
    private func postSystemDefinedKey(_ keyType: Int) throws {
        guard AccessibilityPermissionChecker.isTrusted(prompt: false) else {
            throw KeyboardBrightnessError.accessibilityPermissionRequired
        }

        post(keyType: keyType, flags: 0xA00)
        post(keyType: keyType, flags: 0xB00)
    }

    /// NSEvent is used rather than raw HID calls because it compiles cleanly in a sandboxed SwiftUI target.
    private func post(keyType: Int, flags: Int) {
        let data1 = (keyType << 16) | flags
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )

        event?.cgEvent?.post(tap: .cghidEventTap)
    }
}
