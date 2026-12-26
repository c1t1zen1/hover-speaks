import Foundation

/// Whether the click that starts a write is needed, when its text already has the cursor.
///
/// The click puts the cursor where Holo points: without it, words meant for the second paragraph land wherever the cursor was, and
/// the field reads back as if all went well. But the same click drops a selection, so that words meant to take the place of the
/// selected ones are added beside them, and a small field can close on it. So it is left out only where it is not needed: the
/// whole field is written, it is empty, Hover has just selected something there, the cursor is at that place already, or the user
/// asked for it.
struct CaretAim: Equatable, Sendable {
    /// The text replaces all of the field or goes to its end, or the field has one line: the cursor's place does not matter.
    var wholeField = false
    /// UTF-16 units in the field. Nil: the app does not say.
    var length: Int?
    /// What is selected. An empty range is the cursor. Nil: the app does not say.
    var selection: NSRange?
    /// Where that is on the screen. Nil: the app does not say.
    var bounds: CGRect?
    /// What Hover's own last actions left there.
    var trace = Trace()
    /// The user asked to write where the cursor is (`atCursor`).
    var asked = false

    /// What Hover's last actions did to the cursor. The user's own click or key clears it.
    struct Trace: Equatable, Sendable {
        /// Where Hover aimed when it last put the cursor there, while nothing has moved it since. Holo often gives the same point
        /// for "the note" at every write: the next line follows the last one.
        var aim: CGPoint?
        /// It selected something: a double-click, cmd+a, shift with an arrow.
        var selects = false

        mutating func follow(_ command: Command, pointer: CGPoint) {
            switch command {
            case .click(_, _, .left, let count, let holding): self = .init(aim: pointer, selects: count > 1 || !holding.isEmpty)
            case .type, .typeReplacing, .typeAppending: selects = false
            case .edit, .undo: self = .init()
            case .press(let keys, _):
                let extends = keys.contains("shift") && ["left", "right", "up", "down", "home", "end"].contains(keys.last ?? "")
                self = .init(selects: extends || Set(keys) == ["cmd", "a"])
            case .drag: self = .init(selects: true)
            // The cursor stays in its text, but another part of it is now under that point.
            case .scroll, .scrollBy: aim = nil
            case .click, .hold, .open, .url, .display: self = .init()
            default: break
            }
        }
    }

    enum Verdict: String, Sendable {
        case click
        case wholeField, empty, selection, asked, sameAim, sameCaret
        var clicks: Bool { self == .click }
    }

    func verdict(at point: CGPoint) -> Verdict {
        if wholeField { return .wholeField }
        if length == 0 { return .empty }
        if let selection, selection.length > 0 {
            let whole = length.map { selection.length >= $0 } ?? false
            // The user's own cmd+a is no order to replace everything: `mode` is.
            if whole { return trace.selects ? .selection : .click }
            guard let bounds else { return trace.selects ? .selection : .click }
            return bounds.insetBy(dx: -6, dy: -6).contains(point) ? .selection : .click
        }
        if asked { return .asked }
        if let aim = trace.aim, abs(aim.x - point.x) <= 8, abs(aim.y - point.y) <= 8 { return .sameAim }
        // Less than a letter away: the click could only be less exact.
        if let bounds, bounds.insetBy(dx: -4, dy: -2).contains(point) { return .sameCaret }
        return .click
    }

    /// "Write it where my cursor is", "keep writing": Holo then points at the text, not at a place in it. Not with a place of its own
    /// ("continue after the second paragraph").
    static func atCursor(_ request: String) -> Bool {
        let t = request.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        func has(_ words: String) -> Bool { t.range(of: #"\b(?:"# + words + #")\b"#, options: .regularExpression) != nil }
        if has("(?:my|the|text) (?:cursor|caret)|insertion point|(?:mon|le) curseur|point d.insertion") { return true }
        return has("(?:continue|keep|go on|carry on) (?:writing|typing|the (?:text|sentence))|continue[rz]? (?:d.ecrire|a ecrire|le texte|la phrase)")
            && !has("after|before|under|below|above|between|apres|avant|sous|entre|dessous|dessus")
    }
}
