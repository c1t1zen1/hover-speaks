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
    /// Where things are, whatever they are.
    private static let places = list(
        "top bottom left right upper lower middle center centre corner side edge hand page window dialog popup panel bar toolbar sidebar header footer "
            + "screen menu form haut bas gauche droite milieu coin fenetre barre outils ecran entete laterale")
    /// Words that start a place.
    private static let leads = list("at in on of to near inside within from under below above beside next by en a au aux dans sur sous pres du de des cote")
}
