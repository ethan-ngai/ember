import AppKit
import os
import ServiceManagement

/// The latest things Ember did, for bug reports. Also in Console, which keeps them after a crash:
/// `log show --last 1h --predicate 'subsystem == "com.ethanngai.ember"'`.
final class History {
    private static let logger = Logger(subsystem: "com.ethanngai.ember", category: "events")
    private static let limit = 30

    private(set) var entries: [(date: Date, text: String)] = []

    func add(_ text: String) {
        Self.logger.notice("\(text, privacy: .public)")
        entries.append((.now, text))
        if entries.count > Self.limit { entries.removeFirst() }
    }
}

extension Bundle {
    var version: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "–" }
    var build: String { infoDictionary?["CFBundleVersion"] as? String ?? "–" }
}

extension AppModel {
    func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnostics, forType: .string)
    }

    /// For bug reports, which are public: nothing in here may identify the user.
    var diagnostics: String {
        let reactions = Condition.allCases.compactMap { condition in
            settings.reactions[condition].map { "\(condition.rawValue) → \($0.rawValue)" }
        }
        let rows: [(String, String)] = [
            ("Ember", "\(Bundle.main.version) (\(Bundle.main.build))"),
            ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
            ("Mac", SettingsStore.macModel),
            ("Keyboard backlight", problem.map(Self.describe) ?? "Supported"),
            ("Level", "\(level)"),
            ("Held by", isHolding ? "Ember" : "macOS"),
            ("Dims with", backlight.map { $0.canSetDuty ? "Direct writes" : "Fades" } ?? "–"),
            ("Target duty", heldDuty.map { "\($0) of 960" } ?? "–"),
            ("Measured duty", backlight?.duty.map { "\($0) of 960" } ?? "–"),
            ("macOS floor duty", store.loadFloorDuty().map { String(format: "%.2f of 960", $0) } ?? "Not measured"),
            ("macOS brightness", backlight?.brightness.map { String(format: "%.4f", $0) } ?? "–"),
            ("Active exception", activeReaction.map { "\($0.condition.rawValue) → \($0.reaction.rawValue)" } ?? "None"),
            ("Exceptions", reactions.isEmpty ? "None" : reactions.joined(separator: ", ")),
            ("Schedule", (settings.schedule.triggers.isEmpty
                ? "Never" : settings.schedule.triggers.map(\.rawValue).sorted().joined(separator: ", "))
                + (isScheduleActive ? " (active)" : "")),
            ("Focus filter", FocusFilter.isDimming ? "Dimming" : "Off"),
            ("Follows", settings.brightness.source.map { source in
                let stops = settings.curve(for: source).positions.map { String(format: "%.2f", $0) }
                return "\(source.rawValue) at " + stops.joined(separator: ", ")
            } ?? "Nothing"),
            ("Room light", RoomLight.lux().map { String(format: "%.1f lux", $0) } ?? "No reading"),
            ("Screen brightness", ScreenBrightness.current().map { String(format: "%.2f", $0) } ?? "No reading"),
            ("Off when idle", settings.idleTimeout.map {
                "\(Int($0)) s" + (settings.wakesOnlyForTyping ? ", until typing" : "")
            } ?? "Never"),
            ("Brightness keys", settings.brightnessKeyModifiers.isEmpty
                ? "Off" : BrightnessKeyTap.isPermitted ? "On" : "No Accessibility access"),
            ("Custom shortcuts", "\(settings.hotKeys.count)"),
            ("Open at login", Self.describe(SMAppService.mainApp.status)),
        ]
        let events = history.entries.map { entry in
            entry.date.formatted(.iso8601.time(includingFractionalSeconds: false)) + " " + entry.text
        }
        return (rows.map { $0 + ": " + $1 } + ["", "Recent events (UTC):"] + events).joined(separator: "\n")
    }

    private static func describe(_ problem: BacklightProblem) -> String {
        switch problem {
        case .noBacklitKeyboard: "No backlit keyboard found"
        case .incompatibleSystem(let missing): "Not compatible, missing \(missing)"
        }
    }

    private static func describe(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled: "On"
        case .requiresApproval: "Needs approval in System Settings"
        case .notRegistered, .notFound: "Off"
        @unknown default: "Unknown (\(status.rawValue))"
        }
    }
}
