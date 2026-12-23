import Foundation
import Observation
import Sparkle

/// Finds and installs new versions. Homebrew users can use `brew upgrade` as well.
@Observable
final class Updater: NSObject {
    /// Found by a scheduled check, and not installed yet.
    private(set) var availableVersion: String?
    private(set) var checksAutomatically = false

    /// Off in builds from Xcode, which the latest release would replace: only `scripts/release.sh` sets a real
    /// build number.
    let isEnabled = Bundle.main.infoDictionary?["CFBundleVersion"] as? String != "1"

    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self
    )

    func start() {
        guard isEnabled else { return }
        controller.startUpdater()
        checksAutomatically = controller.updater.automaticallyChecksForUpdates
    }

    /// Shows the result in a window, or the update already found.
    func check() {
        guard isEnabled else { return }
        controller.checkForUpdates(nil)
    }

    func setChecksAutomatically(_ isOn: Bool) {
        controller.updater.automaticallyChecksForUpdates = isOn
        checksAutomatically = isOn
    }
}

/// Ember has no Dock icon, so a window that opens by itself would either interrupt or get lost behind others.
/// Updates found in the background wait in the menu bar panel instead.
extension Updater: SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate { availableVersion = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
