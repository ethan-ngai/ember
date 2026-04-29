#!/usr/bin/env swift

import AppKit
import ApplicationServices
import Foundation

/// CLI errors explain the practical limitation because synthetic events are write-only.
enum KBControlError: LocalizedError {
    case accessibilityPermissionRequired
    case unsupportedCommand(String)
    case unsupportedRead

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionRequired:
            "Accessibility permission is required to post keyboard brightness events."
        case .unsupportedCommand(let command):
            "Unsupported command: \(command)"
        case .unsupportedRead:
            "Reading keyboard brightness is not available through the synthetic-key prototype."
        }
    }
}

/// Standalone prototype mirrors the app fallback path so hardware behavior can be tested without launching SwiftUI.
final class KBControl {
    private enum KeyType {
        static let illuminationDown = 22
        static let illuminationUp = 21
    }

    /// Absolute reads are reserved for a future direct CoreBrightness backend.
    func get() throws -> Double {
        throw KBControlError.unsupportedRead
    }

    /// Absolute writes approximate the requested level by resetting low and stepping upward.
    func set(_ value: Double) throws {
        let clamped = min(max(value, 0), 1)
        try off()

        let steps = Int((clamped * 16).rounded())
        for _ in 0..<steps {
            try up()
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    /// Up is exposed directly so timing experiments can interrupt the native fade manually.
    func up() throws {
        try post(keyType: KeyType.illuminationUp)
    }

    /// Down is exposed directly because it is the entry point into the fade interval Ember exploits.
    func down() throws {
        try post(keyType: KeyType.illuminationDown)
    }

    /// Off repeats down events to tolerate keyboards with different native step counts.
    func off() throws {
        for _ in 0..<18 {
            try down()
            Thread.sleep(forTimeInterval: 0.015)
        }
    }

    /// Accessibility trust is checked at the boundary so failed experiments do not silently do nothing.
    private func post(keyType: Int) throws {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else {
            throw KBControlError.accessibilityPermissionRequired
        }

        post(keyType: keyType, flags: 0xA00)
        post(keyType: keyType, flags: 0xB00)
    }

    /// System-defined NSEvents match the media-key path macOS already routes to keyboard illumination.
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

/// A tiny parser keeps the research spike easy to run from Terminal while the app remains the production target.
func run(arguments: [String]) throws {
    let control = KBControl()
    let command = arguments.dropFirst().first ?? "help"

    switch command {
    case "get":
        print(try control.get())
    case "set":
        guard let rawValue = arguments.dropFirst(2).first, let value = Double(rawValue) else {
            throw KBControlError.unsupportedCommand("set requires a 0...1 value")
        }
        try control.set(value)
    case "up":
        try control.up()
    case "down":
        try control.down()
    case "off":
        try control.off()
    default:
        throw KBControlError.unsupportedCommand(command)
    }
}

do {
    try run(arguments: CommandLine.arguments)
} catch {
    fputs("\(error.localizedDescription)\n", stderr)
    exit(1)
}
