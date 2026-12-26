import Foundation
@testable import DiveKit

// What Hover says of what it shows: words, and only as many as the user wants to hear.
func spokenTextChecks() {
    for (shown, said) in [
        ("**Done.** The _file_ is *saved*.", "Done. The file is saved."), ("See [the page](https://a.example/x_(y)?z=1 \"Title\").", "See the page."),
        ("It is at https://a.example/x?y=1&z=2.", "It is at a link."), ("Go to <https://a.example>, then www.b.example/c.", "Go to a link, then a link."),
        ("Write to camille@example.com", "Write to camille@example.com."), ("Send this email to **Camille**?", "Send this email to Camille?"),
        ("Press `cmd+v`, then run `rm -rf $HOME`.", "Press cmd+v, then run some code."), ("```swift\nlet x = 1\n```", ""),
        ("Look:\n```\nls\n```\nGood", "Look: Good."), ("# Today\n- Standup\n- [x] Design review!\n1. Lunch", "Today. Standup. Design review! Lunch."),
        ("| City | Sky |\n|---|:---:|\n| Paris | grey |", "City, Sky. Paris, grey."), ("Great 🎉👩‍👩‍👧 job ✅!", "Great job !"), ("✨", ""), ("—", ""), ("---", ""),
        ("It is 3 * 4 and snake_case_name, 5 > 3.", "It is 3 * 4 and snake_case_name, 5 > 3."), ("Open Settings › Vault → Keys", "Open Settings, Vault, Keys."),
        ("Press ⌘⇧T", "Press Command Shift T."), ("Saved in ~/Documents/2026/report.pdf.", "Saved in report.pdf."),
        ("Open /etc/hosts and/or 24/7", "Open hosts and/or 24/7."),
        ("R&amp;D costs 5&nbsp;%<br>Yes", "R&D costs 5 %. Yes."), ("Prices rose[1] by 4 %[^2].", "Prices rose by 4 %."),
        ("a < b and c > d", "a < b and c > d."),
        ("> Quoted\n> twice", "Quoted. twice."), ("मेरी आवाज़ क्‍या है", "मेरी आवाज़ क्‍या है."), ("\\*Not bold\\*", "*Not bold*"), ("", ""),
    ] {
        let words = SpokenText.words(shown)
        check(words == said, "\(shown) is said as \(words)")
    }
    check(SpokenText.words("Voir https://a.example.", language: "fr-FR") == "Voir un lien.", "in the language of the voice")
    check(SpokenText.words("詳しくは[こちら](https://a.example)", language: "ja-JP") == "詳しくはこちら。", "and with its full stop")

    // What each level says.
    for (kind, quiet, normal) in [
        (SpokenText.Kind.question, true, true), (.error, true, true), (.answer, false, true), (.aside, false, true), (.done, false, true),
        (.step, false, false),
    ] {
        check(
            SpokenText.says(kind, at: .quiet) == quiet && SpokenText.says(kind, at: .normal) == normal && SpokenText.says(kind, at: .chatty),
            "\(kind) at each level")
    }
    let long = "One. Two. Three. Four?"
    check(SpokenText.lines(long, as: .question, talk: .quiet, language: "en") == ["One.", "Two.", "Three.", "Four?"], "a question is said whole")
    check(SpokenText.lines(long, as: .error, talk: .quiet, language: "en") == ["One.", "Two."], "an error in two sentences")
    check(SpokenText.lines(long, as: .aside, talk: .quiet, language: "en").isEmpty, "a quiet Hover keeps answers for the screen")

    /// An answer written letter by letter: what is said before its end, and after.
    func aloud(_ text: String, _ talk: Talk, asks: Bool = false, order: Bool = false, final: String? = nil, language: String = "en-US") -> [[String]] {
        var answer = AnswerAloud(talk: talk, language: language), early: [String] = []
        for end in text.indices { early += answer.write(String(text[...end])) }
        return [early, answer.end(final ?? text, asks: asks, order: order)]
    }
    let day = "You have **three** meetings today. The first is at 9. It is with Paul. The last one is at 5."
    check(aloud(day, .quiet) == [[], []], "quiet: an answer is only shown")
    check(
        aloud(day, .normal) == [["You have three meetings today."], ["The first is at 9."]],
        "normal: the first sentence at once, two in all: \(aloud(day, .normal))")
    check(
        aloud(day, .chatty) == [["You have three meetings today.", "The first is at 9.", "It is with Paul."], ["The last one is at 5."]],
        "chatty: everything, as it is written")
    let which = "I found four trains. The first leaves at 8. The last at 11. Which one would you like?"
    check(aloud(which, .normal, asks: true) == [["I found four trains."], ["Which one would you like?"]], "the question is one of the two sentences")
    check(aloud(which, .quiet, asks: true) == [[], ["Which one would you like?"]], "quiet: the question alone")
    let order = "Your cart has two pizzas. Delivery is free. The total is 31.50 euros. Shall I place the order?"
    check(
        aloud(order, .normal, asks: true, order: true) == [
            ["Your cart has two pizzas."], ["Delivery is free.", "The total is 31.50 euros.", "Shall I place the order?"],
        ],
        "an order is said whole: the user hears its total before the question")
    check(aloud(order, .quiet, asks: true, order: true)[1].count == 4, "whatever the level")
    let list = "You have three meetings:\n- 9:00 Standup\n- 10:30 Design\n- 14:00 Call\n\nAnything else is free. Enjoy."
    check(
        aloud(list, .normal) == [["You have three meetings:"], ["9:00 Standup. 10:30 Design. 14:00 Call.", "Anything else is free."]],
        "a list goes with its sentence")
    let many = "All of them:\n" + (1...30).map { "\($0). Item number \($0)" }.joined(separator: "\n")
    check(aloud(many, .normal)[1] == [(1...5).map { "Item number \($0)." }.joined(separator: " ")], "a long list is not read out: \(aloud(many, .normal)[1])")
    check(aloud(many, .chatty).joined().count == 31, "unless the user wants all of it")

    // The final text is not the one that was written.
    check(aloud("It is open. It cl", .normal, final: "It is open. It closes at 6.") == [["It is open."], ["It closes at 6."]], "the end of a sentence")
    check(aloud("It is open. Yes. Now", .normal, final: "It is **open**. Until 6.") == [["It is open."], ["Until 6."]], "nothing is said twice")
    check(aloud("It is open. Yes. Now", .chatty, final: "It is closed. Yes.") == [["It is open.", "Yes."], ["It is closed."]], "what changed is said")
    check(aloud("```\nlet x = 1\n```", .normal) == [[], ["The answer is on the screen."]], "code alone: where to look")
    check(
        aloud("```\nx\n```", .normal, language: "fr-FR")[1] == ["La réponse est à l’écran."] && aloud("```\nx\n```", .quiet)[1].isEmpty,
        "in French, and not when quiet")
    check(aloud("", .normal) == [[], []] && aloud("Yes", .normal) == [[], ["Yes."]], "a word, or nothing")

    // Steps.
    for (caption, english, french) in [
        ("Click · Dark mode", "Clicking Dark mode.", "Clic sur Dark mode."), ("Click · Send (cmd)", "Clicking Send.", "Clic sur Send."),
        ("Type · my secret plan", "Typing", "J’écris"), ("Go to · https://a.example/b", "Opening a page", "J’ouvre une page"),
        ("Open · Safari", "Opening Safari.", "J’ouvre Safari."), ("Scroll down", "Scrolling", "Je fais défiler"), ("Keys · cmd+a", nil, nil),
        ("Wait", nil, nil),
        ("Click", nil, nil), ("Click · the second result of the list on the left", "Clicking the second result of the list", nil),
    ] as [(String, String?, String?)] {
        check(SpokenText.step(caption, french: false) == english, "\(caption) is told as \(SpokenText.step(caption, french: false) ?? "nothing")")
        if let french { check(SpokenText.step(caption, french: true) == french, "\(caption) in French") }
    }
    check(
        SpokenText.done("nb-NO") == "Ferdig." && SpokenText.done("fr_FR") == "C’est fait." && SpokenText.done("xx") == "Done.", "done, in the user's language")
}
