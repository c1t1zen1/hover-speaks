import AppKit
import DiveKit

/// H's Hover uses the same shortcuts. Say so once, at launch or when it opens later.
extension AppDelegate {
    func watchForOtherHover() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.tellAboutShortcut() }
        }
        // After the launch messages, which would cover it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in self?.tellAboutShortcut() }
    }

    private func tellAboutShortcut() {
        guard !toldAboutShortcut, !agent.running, !agent.voiceActive else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        guard let notice = AppIdentity.shortcutNotice(running: running, talkTaken: talkKeyTaken) else { return }
        toldAboutShortcut = true
        orb.say(notice.text, detail: notice.detail, hold: 10)
    }
}
