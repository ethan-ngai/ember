import ApplicationServices
import Foundation

/// Centralizing the trust check prevents views and backends from disagreeing about when to show the system prompt.
enum AccessibilityPermissionChecker {
    /// The prompt flag is explicit so passive status refreshes never unexpectedly interrupt the user.
    static func isTrusted(prompt: Bool) -> Bool {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
