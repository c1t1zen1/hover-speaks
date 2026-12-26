import AppKit
import ApplicationServices

extension FieldText {
    /// One `edit_text`, bound to the field that has the cursor (TextEdit finds the words).
    ///
    /// The words are selected and the selection is replaced, as a person would do it: the app keeps its own undo, and the rest of the
    /// text keeps its looks. Each of the two is read back, and nothing is replaced before the right words are known to be selected.
    @MainActor struct PartEdit {
        let ref: AXUIElement
        let pid: pid_t
        let window: AXUIElement?
        let change: TextEdit.Change
        /// What was selected before.
        let selection: NSRange?
        let lineBreak: LineBreak

        static let unselected =
            "Hover found the words, but this app does not let it select them. Nothing changed. "
            + "Double-click one word, or click before the first one and click after the last one with hold shift, check the selection on the "
            + "screenshot, then call write without x and y."
        static let stale = "The text changed while Hover looked for the words. Nothing changed. Look at the new screen, then call edit_text again."
        static let terminal = "A terminal's text cannot be edited this way. Nothing changed."

        static func prepare(_ edit: TextEdit) throws -> Self {
            guard let app = NSWorkspace.shared.frontmostApplication else { throw InputError(WriteEvidence.missing) }
            guard !FieldText.awaitsPassword() else { throw InputError(WriteEvidence.blocked) }
            guard !ActionGate.Focus.isTerminal(app.bundleIdentifier) else { throw InputError(terminal) }
            guard let ref = FieldText.focusedField() else { throw InputError(WriteEvidence.missing + ". " + TextEdit.byHand) }
            let role = AXRead.string(ref, kAXRoleAttribute), subrole = AXRead.string(ref, kAXSubroleAttribute)
            guard (role + subrole).range(of: "secure|password", options: [.regularExpression, .caseInsensitive]) == nil,
                AXRead.attr(ref, kAXEnabledAttribute) as? Bool != false, AXRead.attr(ref, "AXEditable") as? Bool != false
            else { throw InputError(WriteEvidence.blocked) }
            // The terminal inside a code editor.
            let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].map { AXRead.string(ref, $0) }
            guard names.allSatisfy({ $0.range(of: #"\bterminal\b"#, options: [.regularExpression, .caseInsensitive]) == nil }) else {
                throw InputError(terminal)
            }
            guard let value = AXRead.attr(ref, kAXValueAttribute) as? String else { throw InputError(TextEdit.byHand) }
            let selection = FieldText.selection(in: ref)
            switch edit.change(in: value, selection: selection) {
            case .failure(let problem): throw InputError(problem.message)
            case .success(let change):
                guard role == kAXTextAreaRole || !change.text.contains(where: \.isNewline) else {
                    throw InputError("A line break could submit this single-line field. Nothing changed.")
                }
                return Self(change, in: ref, pid: app.processIdentifier, app: app.bundleIdentifier, selection: selection)
            }
        }

        init(_ change: TextEdit.Change, in ref: AXUIElement, pid: pid_t, app: String?, selection: NSRange?) {
            (self.ref, self.pid, self.change, self.selection) = (ref, pid, change, selection)
            window = AXRead.node(ref, kAXWindowAttribute)
            lineBreak = change.text.contains(where: \.isNewline) ? .kind(of: ref, app: app) : .full
        }

        func isCurrent() -> Bool {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let focused = FieldText.focusedField(), CFEqual(ref, focused) else {
                return false
            }
            guard let window else { return true }
            return AXRead.node(focused, kAXWindowAttribute).map { CFEqual(window, $0) } ?? false
        }

        /// The words to change are what is selected now. Some web editors count otherwise than their text reads: the words must be the same too.
        var isSelected: Bool {
            guard FieldText.selection(in: ref) == change.range else { return false }
            guard change.range.length > 0, let words = AXRead.attr(ref, kAXSelectedTextAttribute) as? String else { return true }
            return words == change.old
        }

        /// Nobody has changed the text since the words were found in it. A text that cannot be read now is not known to have changed.
        var isUnchanged: Bool { (AXRead.attr(ref, kAXValueAttribute) as? String).map { $0 == change.before } ?? true }

        /// Selects the words. False when the app did not follow.
        func select() async throws -> Bool {
            var range = CFRange(location: change.range.location, length: change.range.length)
            guard let value = AXValueCreate(.cfRange, &range) else { return false }
            _ = AXUIElementSetAttributeValue(ref, kAXSelectedTextRangeAttribute as CFString, value)
            return try await settled(for: 0.25) { isSelected }
        }

        /// The same with the arrow keys, from the nearest end or from the cursor, where the app says what is selected but takes no order.
        func select(with input: InputDriver, checking validate: () throws -> Void) async throws -> Bool {
            guard let keys = KeySelection(change.range, in: change.before, from: FieldText.selection(in: ref)) else { return false }
            if let end = keys.end { try validate(); try await input.press(["cmd", end]) }
            for _ in 0..<keys.moves.count { try validate(); try await input.tap(keys.moves.key) }
            if keys.extends.count > 0 {
                try input.hold("shift")
                defer { input.releaseAll() }
                for _ in 0..<keys.extends.count { try validate(); try await input.tap(keys.extends.key) }
            }
            return try await settled(for: 0.3) { isSelected }
        }

        /// Replaces the selection without keys. False when the app does not offer it.
        func replace() -> Bool {
            AXUIElementSetAttributeValue(ref, kAXSelectedTextAttribute as CFString, change.text as CFString) == .success
        }

        /// The user's cursor goes back where it was, when nothing was changed.
        func restoreSelection() {
            guard let selection else { return }
            var range = CFRange(location: selection.location, length: selection.length)
            if let value = AXValueCreate(.cfRange, &range) { _ = AXUIElementSetAttributeValue(ref, kAXSelectedTextRangeAttribute as CFString, value) }
        }

        enum Outcome { case done, untouched, other, unread }
        func readback() async throws -> Outcome {
            var outcome = Outcome.unread
            _ = try await settled(for: 0.45) {
                guard let now = AXRead.attr(ref, kAXValueAttribute) as? String else { outcome = .unread; return false }
                outcome = now == change.after ? .done : now == change.before ? .untouched : .other
                return outcome == .done
            }
            return outcome
        }

        private func settled(for limit: TimeInterval, _ done: () -> Bool) async throws -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + limit
            while !done() {
                guard ProcessInfo.processInfo.systemUptime < end else { return false }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            return true
        }
    }

    /// The field that a click has just focused: some apps take a moment.
    @MainActor static func awaitFocus(at point: CGPoint) async throws {
        for _ in 0..<15 where !editing(at: point) { try await Task.sleep(nanoseconds: 20_000_000) }
        guard editing(at: point) else { throw InputError(WriteEvidence.missing + ". " + TextEdit.byHand) }
    }
}
