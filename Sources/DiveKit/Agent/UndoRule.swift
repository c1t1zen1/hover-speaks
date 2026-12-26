import Foundation

/// What "undo that" takes back, and what it says when it cannot.
///
/// Words that Hover changed in a text come back by themselves, as long as the text is still what Hover left. For the rest there is ⌘Z,
/// which takes back the last thing in the app, whoever did it: it is pressed once, only where Hover was the last to change something,
/// and never after the user has typed there. A click may have changed nothing, and ⌘Z would then take back the user's own work.
struct UndoRule: Equatable, Sendable {
    /// The last thing Hover changed.
    enum Change: Equatable, Sendable {
        case nothing
        /// Words in a text that was read before and after.
        case text
        /// Typed where nothing could be read back, pasted, cut, deleted, formatted: the app's own undo knows it.
        case keys
        /// It had an effect outside the document. Nil: the user agreed to it, and nobody could tell what it does.
        case final(Effect?)
        /// A click, an app or a page opened, files, cells.
        case other
        case background
    }
    enum Effect: String, Sendable { case send, delete, buy, publish, call, other }

    var change = Change.nothing
    /// The text is still what Hover left.
    var holds = false
    /// The same app and window are in front.
    var inFront = false
    /// The user has typed in that app since.
    var typedSince = false
    /// The text can be read, and somebody has changed it since: dictated, pasted or dragged words come without a key.
    var changedSince = false

    enum Plan: Equatable, Sendable { case restore, press, refuse(Refusal) }
    enum Refusal: Equatable, Sendable { case nothing, final(Effect?), typed, changed, elsewhere, other, background }

    var plan: Plan {
        switch change {
        case .nothing: return .refuse(.nothing)
        case .final(let effect): return .refuse(.final(effect))
        case .other: return .refuse(.other)
        case .background: return .refuse(.background)
        case .text where holds: return .restore
        case .text, .keys:
            if typedSince { return .refuse(.typed) }
            if changedSince { return .refuse(.changed) }
            return inFront ? .press : .refuse(.elsewhere)
        }
    }

    // MARK: what the keys do

    enum Keys: Equatable, Sendable { case edits, looks, acts }
    /// Keys that change the text or the document, that only look around, or that do something else.
    static func reads(_ keys: [String]) -> Keys {
        let names = ["command": "cmd", "option": "alt", "opt": "alt", "control": "ctrl", "backspace": "delete", "enter": "return"]
        let all = keys.map { names[$0.lowercased()] ?? $0.lowercased() }, key = all.last ?? "", held = Set(all.dropLast())
        if ["up", "down", "left", "right", "home", "end", "pageup", "pagedown", "escape", "tab"].contains(key) { return .looks }
        if held.contains("cmd") {
            if ["c", "a", "f", "g", "s", "l", "=", "-", "0", "+"].contains(key) { return .looks }
            return held == ["cmd"] && ["v", "x", "b", "i", "u"].contains(key) || held == ["cmd", "shift"] && ["v", "z"].contains(key)
                || held == ["cmd", "alt", "shift"] && key == "v" ? .edits : .acts
        }
        // A letter alone is a page's shortcut: it archives a mail as well as it writes.
        return !held.contains("ctrl") && ["delete", "del", "forwarddelete", "forward_delete"].contains(key) ? .edits : .acts
    }

    /// ⌘Z itself. Hover's change is taken back then, and another ⌘Z would go on to what was there before it.
    static func isUndo(_ keys: [String]) -> Bool { Set(keys.map { $0.lowercased() == "command" ? "cmd" : $0.lowercased() }) == ["cmd", "z"] }

    // MARK: what the user is told

    static func told(_ refusal: Refusal, app: String?, french: Bool) -> String {
        let place = app.map { french ? " dans \($0)" : " in \($0)" } ?? ""
        switch refusal {
        case .nothing: return french ? "Je n’ai rien changé que je puisse annuler." : "I haven’t changed anything that I can undo."
        case .final(.send): return french ? "C’est envoyé : je ne peux pas le reprendre." : "That was sent. I can’t take it back."
        case .final(.delete):
            return french
                ? "C’était une suppression\(place) : je ne peux pas l’annuler. Regardez dans la corbeille."
                : "That was a deletion\(place). I can’t undo it. Look in the Trash."
        case .final(.buy):
            return french
                ? "C’était une commande ou une réservation : je ne peux pas l’annuler. Voyez avec le vendeur."
                : "That was an order or a booking. I can’t undo it. Contact the seller."
        case .final(.publish):
            return french
                ? "C’est publié : je ne peux pas le reprendre. Supprimez-le sur le site." : "That is published. I can’t take it back. Delete it on the site."
        case .final(.call): return french ? "C’était un appel : je ne peux pas l’annuler." : "That was a call. I can’t undo it."
        case .final:
            return french ? "Vous aviez accepté cette étape\(place) : je ne peux pas l’annuler." : "You agreed to that step\(place), and I can’t undo it."
        case .typed:
            return french
                ? "Vous avez écrit\(place) depuis : je n’annule rien, pour ne pas toucher à votre texte."
                : "You have typed\(place) since, so I left it alone: undoing now could take back your own words."
        case .changed:
            return french
                ? "Le texte a changé depuis\(place) : je n’annule rien, pour ne pas toucher à ce que vous avez fait."
                : "The text has changed since\(place), so I left it alone: undoing now could take back your own change."
        case .elsewhere:
            return french
                ? "Mon dernier changement était\(app.map { " dans \($0)" } ?? " dans une autre fenêtre"). Revenez-y, puis redemandez-moi."
                : "My last change was \(app.map { "in \($0)" } ?? "in another window"). Go back there, then ask me again."
        case .other:
            return french
                ? "Ma dernière action\(place) n’était pas une modification de texte : je ne peux pas l’annuler. ⌘Z y arrivera peut-être."
                : "My last step\(place) was not a text edit, so I can’t undo it. ⌘Z there may."
        case .background:
            return french ? "Je ne peux pas annuler ce que j’ai fait en arrière-plan\(place)." : "I can’t undo what I did in the background\(place)."
        }
    }

    /// The user or a slow app got in the way.
    static func failed(french: Bool) -> String { french ? "Je n’ai pas pu annuler. Essayez ⌘Z." : "I couldn’t undo that. Try ⌘Z." }

    static func pressed(app: String?, french: Bool) -> String {
        let place = app.map { french ? " dans \($0)" : " in \($0)" } ?? ""
        return french
            ? "J’ai fait ⌘Z une fois\(place). Vérifiez que c’est bien ce que vous vouliez."
            : "I pressed ⌘Z once\(place). Check that it took back what you meant."
    }

    /// `old`: the words that are back. `new`: those Hover had put there.
    static func restored(old: String, new: String, app: String?, french: Bool) -> String {
        let place = app.map { french ? " dans \($0)" : " in \($0)" } ?? ""
        func quoted(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let short = line.count > 60 ? line.prefix(60) + "…" : line
            return french ? "« \(short) »" : "“\(short)”"
        }
        let had = !old.allSatisfy(\.isWhitespace), has = !new.allSatisfy(\.isWhitespace)
        switch (had, has) {
        case (true, true):
            return french ? "J’ai remis \(quoted(old)) à la place de \(quoted(new))\(place)." : "I put back \(quoted(old)) in place of \(quoted(new))\(place)."
        case (true, false): return french ? "J’ai remis \(quoted(old))\(place)." : "I put \(quoted(old)) back\(place)."
        case (false, true): return french ? "J’ai retiré \(quoted(new))\(place)." : "I took out \(quoted(new))\(place)."
        case (false, false): return french ? "J’ai remis le texte comme avant\(place)." : "I put the text back as it was\(place)."
        }
    }

    // MARK: the words that ask for it

    /// The line that a whole request of these words stands for. "annule" and "cancel" alone stop Hover, or say no (SpokenLanguage,
    /// UserAsk): they are not here.
    static let english = [
        "undo", "undo that", "undo it", "undo this", "undo last change", "undo your last change", "undo what you did", "undo what you just did",
        "take that back", "take it back",
    ]
    static let inFrench = [
        "defais", "defais ca", "annule ca", "annule cela", "annule derniere modification", "annule ta derniere modification", "annule ce que tu viens faire",
        "annule ce que tu as fait",
    ]
}

/// The arrow keys that select a part of a text, from the end that is nearest.
struct KeySelection: Equatable, Sendable {
    /// ⌘ with this key first goes to the start or the end of the text. Nil: from the cursor.
    var end: String?
    var moves: (key: String, count: Int)
    /// With shift held.
    var extends: (key: String, count: Int)

    static func == (a: Self, b: Self) -> Bool { a.end == b.end && a.moves == b.moves && a.extends == b.extends }

    /// Nil when it takes more than `limit` keys: too long to watch, and too easy to disturb.
    init?(_ range: NSRange, in text: String, from cursor: NSRange?, limit: Int = 80) {
        // An arrow goes over a whole letter, an emoji included.
        func letters(_ from: Int, _ to: Int) -> Int { (text as NSString).substring(with: NSRange(location: from, length: to - from)).count }
        let size = text.utf16.count
        guard NSMaxRange(range) <= size else { return nil }
        let length = letters(range.location, NSMaxRange(range))
        guard length <= limit else { return nil }
        var best: Self?, least = limit + 1
        for (start, end) in [(cursor.flatMap { $0.length == 0 && $0.location <= size ? $0.location : nil }, nil), (0, "up"), (size, "down")]
            as [(Int?, String?)]
        {
            guard let start else { continue }
            for (edge, key) in [(range.location, "right"), (NSMaxRange(range), "left")] {
                guard abs(edge - start) <= 4 * limit else { continue }
                let steps = letters(min(edge, start), max(edge, start)), cost = steps + length + (end == nil ? 0 : 1)
                guard cost < least else { continue }
                least = cost
                best = Self(end: end, moves: (edge > start ? "right" : "left", steps), extends: (key, length))
            }
        }
        guard let best else { return nil }
        self = best
    }
    private init(end: String?, moves: (String, Int), extends: (String, Int)) { (self.end, self.moves, self.extends) = (end, moves, extends) }
}
