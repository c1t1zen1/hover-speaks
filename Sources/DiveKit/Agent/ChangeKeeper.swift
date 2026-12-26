import AppKit
import ApplicationServices

/// Remembers the last thing Hover changed, for "undo that" (UndoRule). The words stay in memory and are never logged.
@MainActor final class ChangeKeeper {
    struct Record {
        let change: UndoRule.Change
        let pid: pid_t?
        let app: String?
        let bundleID: String?
        let window: AXUIElement?
        /// The words that changed, and their field.
        var words: (edit: TextEdit.Change, field: AXUIElement)?
        fileprivate let request: Int
    }
    private(set) var last: Record?
    /// The user has typed in that app since. Their keys are not kept: only that there was one.
    private(set) var typedSince = false
    private var monitor: Any?
    private var request = 0

    /// What follows is for another request of the user: "undo that" is about that one.
    func newRequest() { request += 1 }

    func edited(_ edit: TextEdit.Change, in field: AXUIElement) { note(.text, words: (edit, field)) }

    func note(_ change: UndoRule.Change, words: (edit: TextEdit.Change, field: AXUIElement)? = nil, background: BackgroundTarget? = nil) {
        // A click or a saved file after the edit is a step of the same request.
        if change == .other, let last, last.request == request, last.change != .nothing { return }
        let undoable = change == .text || change == .keys
        let app = background.flatMap { NSRunningApplication(processIdentifier: $0.pid) } ?? NSWorkspace.shared.frontmostApplication
        last = Record(
            change: change, pid: app?.processIdentifier, app: background?.name ?? app?.localizedName, bundleID: app?.bundleIdentifier,
            window: undoable ? app.flatMap { Self.window(of: $0.processIdentifier) } : nil, words: words, request: request)
        typedSince = false
        watch(undoable)
    }

    func forget() {
        last = nil
        watch(false)
    }

    /// The same app and window as when Hover changed something.
    var inFront: Bool {
        guard let last, let pid = last.pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        guard let window = last.window else { return true }
        return Self.window(of: pid).map { CFEqual(window, $0) } ?? false
    }

    /// The text is still what Hover left.
    var holds: Bool {
        guard let words = last?.words else { return false }
        return AXRead.attr(words.field, kAXValueAttribute) as? String == words.edit.after
    }

    private static func window(of pid: pid_t) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.1)
        return AXRead.node(root, kAXFocusedWindowAttribute)
    }

    /// Between two tasks nobody else listens to the keys. The first one the user types in that app ends it.
    private func watch(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on, InputDriver.reached == nil else { return }  // a self-test has no user
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Arrows and escape write nothing.
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != InputDriver.tag, ![53, 123, 124, 125, 126].contains(event.keyCode) else {
                return
            }
            MainActor.assumeIsolated {
                guard let self, NSWorkspace.shared.frontmostApplication?.processIdentifier == self.last?.pid else { return }
                self.typedSince = true
                self.watch(false)
            }
        }
    }
}
