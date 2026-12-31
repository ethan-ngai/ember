import AppIntents

extension Notification.Name {
    static let focusFilterDidChange = Notification.Name("EmberFocusFilterDidChange")
}

/// Offered in System Settings > Focus, where the user adds it to Sleep or any other Focus. Apps may not ask
/// which Focus is on, but macOS tells this filter when its own begins and ends.
struct FocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Dim the Keyboard"
    static let description = IntentDescription("Dims the keyboard with Ember while this Focus is on.")

    /// Off by default because macOS ends a Focus by running the filter with its default values.
    @Parameter(title: "Dim the keyboard", default: false)
    var dims: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: dims ? "Dim the keyboard" : "Leave the keyboard alone")
    }

    /// Whether a Focus with this filter is on.
    @MainActor private(set) static var isDimming = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.set(dims)
        return .result()
    }

    /// For a Focus that began before Ember was launched.
    @MainActor
    static func refresh() async {
        // Throws when no Focus with this filter is on.
        set((try? await current)?.dims ?? false)
    }

    @MainActor
    private static func set(_ isDimming: Bool) {
        guard isDimming != Self.isDimming else { return }
        Self.isDimming = isDimming
        NotificationCenter.default.post(name: .focusFilterDidChange, object: nil)
    }
}
