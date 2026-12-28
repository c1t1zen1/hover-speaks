import AppKit
import DiveKit
import Sparkle

/// Keeps Hover up to date with Sparkle: it asks GitHub for the latest version, downloads it, and installs it when Hover quits,
/// or at once from "Restart to Update". Sparkle refuses a download that is not signed like the running app.
/// Hover Speaks has no update feed: scripts/build.sh adds one only when HOVER_FEED_URL is set, and H's is never used.
@MainActor final class Updater: NSObject, SPUUpdaterDelegate {
    static let available = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil

    /// The version that is downloaded and waits for Hover to quit.
    private(set) var ready: String? { didSet { if ready != oldValue { onChange?() } } }
    var onChange: (() -> Void)?
    private var controller: SPUStandardUpdaterController?
    private var installNow: (() -> Void)?
    private var retry: Timer?

    /// Nothing is sent on its own before the terms are accepted, while the switch is off, or while everything stays on this Mac.
    private var allowed: Bool { Terms.accepted && Preferences.checkForUpdates && !LocalOnly.on }

    /// Checks now, then about once a day.
    func start() {
        guard Self.available, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        // The same for everyone: Sparkle would otherwise send Hover's version, and macOS the user's languages.
        controller.updater.userAgentString = "Hover-update-check"
        controller.updater.httpHeaders = ["Accept-Language": "en"]
        follow(controller.updater)
        do { try controller.updater.start() } catch { return NSLog("Hover cannot update itself: \(error.localizedDescription)") }
        checkQuietly()
    }

    /// Call it when the terms are accepted or the switch changes.
    func refresh() {
        guard let updater = controller?.updater else { return }
        follow(updater)
        checkQuietly()
    }

    /// "Check for Updates…": Sparkle's window says what it finds.
    func check() {
        if LocalOnly.on, !agreesToAsk() { return }
        controller?.checkForUpdates(nil)
    }

    private func agreesToAsk() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Ask GitHub for a new version?"
        alert.informativeText =
            "You chose that nothing leaves this Mac. This check goes online once: GitHub sees your IP address, and nothing of your work."
        alert.addButton(withTitle: "Check Once")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Installs the version that is ready and opens it.
    func restart() { installNow?() }

    private func follow(_ updater: SPUUpdater) {
        updater.automaticallyChecksForUpdates = allowed
        updater.automaticallyDownloadsUpdates = allowed
    }

    private func checkQuietly() {
        retry?.invalidate()
        guard allowed, ready == nil, let updater = controller?.updater, !updater.sessionInProgress else { return }
        updater.checkForUpdatesInBackground()
    }

    // MARK: Sparkle

    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock installNow: @escaping () -> Void
    ) -> Bool {
        self.installNow = installNow
        ready = item.displayVersionString
        return true
    }

    /// Without a connection, Sparkle would wait for the next day: ask again an hour later.
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard let code = (error as NSError?)?.code, [Int(SUError.appcastError.rawValue), Int(SUError.downloadError.rawValue)].contains(code)
        else { return }
        retry?.invalidate()
        retry = Timer.scheduledTimer(withTimeInterval: 3600, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkQuietly() }
        }
    }
}
