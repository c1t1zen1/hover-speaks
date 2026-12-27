import Foundation

/// Whether Holo's description of a control names it: "the blue Compose button at the top right" is the control called "Compose".
///
/// Every word of the name must be there, in order and side by side, and every other word must be one that people add to any control: an
/// article, a kind, a colour, a place. "Save Draft" is not "Save", "Next to Message" is not "Message", and "the second Reply button"
/// says that there are two. What sends, deletes or pays is not looked for this way: only by its plain name (`AXTarget.exactLabel`).
enum ControlName {
    /// `there`: the control is the one under Holo's own point. It may then be placed by things that code cannot check ("Reply button in
    /// Karim's email"). To move a click to another control, nothing may be left unchecked.
    static func fits(_ description: String, _ name: String, there: Bool) -> Bool {
        let said = words(description), named = words(name)
        guard !named.isEmpty, named.joined().count >= 2, named.count <= said.count else { return false }
        // "Menu", "Tab" or "Left" as a name cannot be told from the words people add.
        guard !named.allSatisfy({ added.contains($0) || places.contains($0) || leads.contains($0) }) else { return said == named }
        return (0...(said.count - named.count)).contains { start in
            guard Array(said[start..<(start + named.count)]) == named, said[..<start].allSatisfy(added.contains) else { return false }
            let rest = said[(start + named.count)...].drop(while: added.contains)
            if there, let first = rest.first, leads.contains(first) { return true }
            return rest.allSatisfy { added.contains($0) || places.contains($0) || leads.contains($0) }
        }
    }

    /// The description starts with the name, and goes on about that control in Holo's own words: "Save button - the small square icon next to
    /// the text “Save”". Or it says what the control is called. Those words are not checked, so this only knows the control right beside
    /// Holo's point (`ControlChoice.near`), never one further away.
    static func opens(_ description: String, _ name: String) -> Bool {
        let said = words(description), named = words(name)
        guard !named.isEmpty, named.joined().count >= 2, named.count <= said.count,
            !named.allSatisfy({ added.contains($0) || places.contains($0) || leads.contains($0) })
        else { return false }
        return (0...(said.count - named.count)).contains { start in
            let before = said[..<start]
            guard Array(said[start..<(start + named.count)]) == named, before.allSatisfy({ added.contains($0) || called.contains($0) }) else { return false }
            let rest = said[(start + named.count)...]
            guard let next = rest.first else { return true }
            if before.contains(where: called.contains), leads.contains(next) { return true }
            let kind = rest.drop(while: looks.contains)
            guard let first = kind.first else { return false }
            // "New tab button" is not a button called "New".
            return plain.contains(first) || kinds.contains(first) && !(kind.dropFirst().first.map { plain.contains($0) || kinds.contains($0) } ?? false)
        }
    }

    /// The place in the description is on the other side of the window from the control. Only when it is far off: "at the top" may be the top
    /// of a dialog in the middle.
    static func misplaced(_ description: String, _ control: CGRect, in window: CGRect) -> Bool {
        guard window.width > 0, window.height > 0 else { return false }
        let said = Set(words(description)), x = (control.midX - window.minX) / window.width, y = (control.midY - window.minY) / window.height
        func has(_ words: String...) -> Bool { !said.isDisjoint(with: words) }
        return has("top", "upper", "haut") && y > 0.75 || has("bottom", "lower", "bas") && y < 0.25 || has("left", "gauche") && x > 0.75
            || has("right", "droite") && x < 0.25
    }

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func list(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }

    /// Said of any control: an article, its kind, its looks.
    private static let added = list(
        "the a an this that its button btn link icon field input tab item option checkbox box toggle switch label text element control "
            + "blue red green grey gray white black purple orange yellow pink dark light small large big little round rounded colored coloured primary "
            + "le la les l un une ce cette bouton lien icone champ onglet case bleu bleue rouge vert verte gris grise blanc blanche noir noire petit petite grand grande"
    )
    /// What says that a name comes next.
    private static let called = list("called named labeled labelled titled marked reading saying appele appelee nomme nommee intitule intitulee")
    /// Words for a control that are seldom the end of its name, and those that often are ("New tab", "Search field").
    private static let plain = list("button btn link icon bouton lien icone")
    private static let kinds = list("tab item option checkbox box toggle switch field input label control element onglet case champ")
    /// How a control looks.
    private static let looks = list(
        "blue red green grey gray white black purple orange yellow pink dark light tiny small large big little round rounded square circular colored coloured")
    /// Where things are, whatever they are.
    private static let places = list(
        "top bottom left right upper lower middle center centre corner side edge hand page window dialog popup panel bar toolbar sidebar header footer "
            + "screen menu form haut bas gauche droite milieu coin fenetre barre outils ecran entete laterale")
    /// Words that start a place.
    private static let leads = list("at in on of to near inside within from under below above beside next by en a au aux dans sur sous pres du de des cote")
}
