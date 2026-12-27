import CoreGraphics
import Foundation

/// Reports that the task itself proves wrong, without a look at the screen: a click that was never made, something missing that was only
/// looked for on one of the displays. Holo is told once and goes on; if it says the same again, that is the answer.
enum ClaimCheck {
    /// "Clicked the Save button successfully", "The button was clicked".
    static func saysClicked(_ claim: String) -> Bool {
        let said = plain(claim)
        guard !has(said, #"\b(not|never|unable|without|if|once|when|before|already|earlier|previously|pas|deja)\b"#, upTo: 90) else { return false }
        return has(
            said,
            #"^((ok|okay|done|sure|great|i|we|have|ve|just|now|successfully) )*(double |right )?(clicked|pressed|tapped)\b"#
                + #"|\b(was|were|been) (successfully )?(clicked|pressed|tapped)\b|^(c est fait )?j ai (bien )?(clique|appuye)\b"#, upTo: 160)
    }

    /// A question about what was done before: the answer may well be that it was clicked.
    static func asksAboutThePast(_ request: String) -> Bool {
        has(plain(request), #"^(did|have|has|was|were|what|which|when|why|how|who|as tu|avez vous|est ce que tu as)\b"#, upTo: 60)
    }

    /// "I couldn't find the Save button", "There is no Desert Castle button on the screen".
    static func saysMissing(_ claim: String) -> Bool {
        has(
            plain(claim),
            #"\b(could ?n t|can ?n?o?t|can t|could not|did ?n t|did not|do ?n t|do not|unable to|not able to|was ?n t able to) (\w+ )?(find|see|locate|spot|identify)\b"#
                + #"|\b(not|is ?n t|are ?n t) (currently |anywhere )?(visible|shown|displayed|present|on (the|this|your) (screen|display|page))\b"#
                + #"|\bthere (is|are) no .{1,60}\b(button|link|icon|window|tab|field|menu|option)s?\b"#
                + #"|\b(ne (vois|trouve) pas|introuvable|pas (visible|affichee?))\b"#, upTo: 400)
    }

    static let notClicked =
        "Not true: you have clicked nothing for this request. What the screen shows comes from before it. Click it now, then look at what changed."

    static func otherDisplays(_ names: [String]) -> String {
        "Not finished: you have not looked at " + names.joined(separator: " or ") + " yet, and it may be there. Call look_at_display for "
            + (names.count == 1 ? "it" : "each one") + " before you say that something is missing."
    }

    static func onDisplay(_ number: Int, _ name: String) -> String {
        "✗ Not clicked: “\(name)” is not on the display you see. Display \(number) has it: call look_at_display with \(number), then click it there."
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US")).lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func has(_ said: String, _ pattern: String, upTo length: Int) -> Bool {
        String(said.prefix(length)).range(of: pattern, options: .regularExpression) != nil
    }
}
