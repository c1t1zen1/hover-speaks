import Foundation

/// Which control Holo means when its point is beside every control that has the name it gave.
///
/// Many “Edit” buttons can be on one screen. The one right next to the point is meant when no other is nearly as close. Otherwise Hover
/// does not guess: Holo is told where each one is. What sends, deletes, pays or closes is never chosen by distance.
enum ControlChoice {
    /// Farther from the point than this, a control is not the obvious one (points).
    static let near: CGFloat = 24
    /// How far around the point controls are looked for.
    static let reach: CGFloat = 220

    /// The control to click among `frames`, all with the right name. `all`: no other control of the window has it, else they are only
    /// those within `reach`.
    static func pick(_ frames: [CGRect], at p: CGPoint, harmless: Bool, all: Bool) -> Int? {
        guard harmless else { return all && frames.count == 1 ? 0 : nil }
        let targets = targets(frames)
        if all, targets.count == 1 { return targets[0] }
        let byDistance = targets.map { (index: $0, away: distance(frames[$0], p)) }.sorted { $0.away < $1.away }
        guard let first = byDistance.first, first.away <= near else { return nil }
        let next = byDistance.count > 1 ? byDistance[1].away : reach
        return next >= max(3 * first.away, first.away + near) ? first.index : nil
    }

    /// The controls that can be told apart: of a button in a row with the same name, the button. Of two in the same place, the later one,
    /// which is inside the other.
    static func targets(_ frames: [CGRect]) -> [Int] {
        let shown = frames.indices.filter { i in
            let frame = frames[i]
            return [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite) && frame.width > 1 && frame.height > 1
        }
        return shown.filter { i in !shown.contains { j in j != i && frames[i].contains(frames[j]) && (frames[j] != frames[i] || j > i) } }
    }

    /// Whether a click on this control goes to its middle, the surest place: a hair off the edge of a tiny button is a miss. Not where the
    /// place itself matters (a text, a slider), nor in something wide that Holo did not name: it may hold what Holo aims at.
    static func centres(_ role: String, _ size: CGSize, named: Bool) -> Bool {
        guard size.width > 1, size.height > 1, size.width.isFinite, size.height.isFinite else { return false }
        let roles: Set = [
            "AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch", "AXLink", "AXTab", "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXDisclosureTriangle",
            "AXMenuBarItem", "AXDockItem",
        ]
        guard roles.contains(role) else { return false }
        return named ? size.width <= 320 && size.height <= 80 : size.width <= 28 && size.height <= 28
    }

    /// From the point to the edge of the control; 0 inside it.
    static func distance(_ frame: CGRect, _ p: CGPoint) -> CGFloat {
        hypot(max(frame.minX - p.x, 0, p.x - frame.maxX), max(frame.minY - p.y, 0, p.y - frame.maxY))
    }

    /// Words of controls that close or leave something: of two such, the wrong one loses the user's place, or their work.
    private static let closing: Set = [
        "close", "quit", "exit", "leave", "end", "stop", "cancel", "dismiss", "discard", "abort", "minimize", "minimise", "hide",
        "fermer", "quitter", "sortir", "arreter", "annuler", "masquer", "reduire", "schliessen", "beenden", "verlassen", "abbrechen", "stoppen",
        "ausblenden", "cerrar", "salir", "cancelar", "detener", "ocultar", "descartar", "fechar", "sair", "parar", "chiudi", "esci", "annulla", "ferma",
        "nascondi", "sluiten", "afsluiten", "annuleren", "verbergen", "zamknij", "zakoncz", "anuluj", "stang", "avsluta", "avbryt", "lukk", "avslutt",
        "luk", "afslut", "annuller", "sulje", "lopeta", "peruuta", "x",
    ]

    /// Whether a name or a description is, or may be, of such a control.
    static func closes(_ label: String) -> Bool {
        let plain = label.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "ß", with: "ss")
        return plain.contains { "×✕✖⨯╳".contains($0) }
            || plain.components(separatedBy: CharacterSet.alphanumerics.inverted).contains(where: closing.contains)
    }

    /// What Holo is told when several controls have the name it gave: where they are, in its own numbers, the nearest first.
    static func places(_ points: [String]) -> String? {
        guard points.count > 1 else { return nil }
        let first = points.prefix(8)
        let list = points.count > 8 ? first.joined(separator: ", ") + "…" : first.dropLast().joined(separator: ", ") + " and " + points[points.count - 1]
        return "Nothing clicked: \(points.count) controls here have that name, at \(list). Click the one you mean, at its own place."
    }
}
