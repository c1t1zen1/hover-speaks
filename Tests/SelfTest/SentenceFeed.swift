import Foundation
@testable import DiveKit

// An answer cut into sentences while it is written: none twice, none that may still change.
func sentenceFeedChecks() {
    for (sentence, parts) in [
        ("The page lists four plans, and the second one is the cheapest for a small team.", 2),
        ("Your flight leaves at 10:45 from gate B 12; boarding begins half an hour before that.", 2),
        ("It is ready, so I sent it.", 1),  // short enough to be made at once
        ("Yes, the second of the two reports that you asked for this morning is in the folder.", 1),  // “Yes,” alone is over too soon
        ("The invoice comes to 1,250,000.00 euros and has to be paid by the end of the month", 1),  // a number is one word
        ("The second of the two reports that you asked for this morning is in the folder, too.", 1),  // nothing worth waiting for after it
        ("Le premier forfait coûte 12 euros par mois, et le deuxième en coûte vingt de plus par an.", 2),
        ("このページには四つのプランがあり、二番目のプランが小さなチームには最も安いのですが、サポートは含まれていませんので、三番目がよいかもしれません。", 2),
    ] {
        let cut = SentenceFeed.opening(sentence)
        check(cut.count == parts, "\(parts) in “\(sentence)”: \(cut)")
        check(cut.joined().filter { !$0.isWhitespace } == sentence.filter { !$0.isWhitespace }, "nothing is lost: \(cut)")
    }
    /// Written letter by letter, as Holo streams it.
    func written(_ text: String) -> (sentences: [String], early: Int) {
        var feed = SentenceFeed(), out: [String] = []
        for end in text.indices { out += feed.feed(String(text[...end])) }
        let early = out.count
        return (out + feed.finish(text), early)
    }
    for (text, sentences) in [
        ("The total is 45 euros. Shall I order it?", ["The total is 45 euros.", "Shall I order it?"]),
        ("It opens at 9.30 and costs 3.50 euros. Closed on Monday.", ["It opens at 9.30 and costs 3.50 euros.", "Closed on Monday."]),
        ("Dr. Martin and Mrs. Lee meet at 10 a.m. Monday. Bring the file.", ["Dr. Martin and Mrs. Lee meet at 10 a.m. Monday.", "Bring the file."]),
        ("It starts at 5 p.m. The room is booked.", ["It starts at 5 p.m.", "The room is booked."]),
        ("J. R. R. Tolkien wrote it, e.g. The Hobbit. He was English.", ["J. R. R. Tolkien wrote it, e.g. The Hobbit.", "He was English."]),
        ("12 St. James St. Apt. 4 is his address. Ring twice.", ["12 St. James St. Apt. 4 is his address.", "Ring twice."]),
        ("See example.com. Then sign in.", ["See example.com.", "Then sign in."]),
        ("It is in https://a.example/x.y?z=1. Next!", ["It is in https://a.example/x.y?z=1.", "Next!"]),
        ("“Really?” she said. Yes.", ["“Really?” she said.", "Yes."]), ("Wait... Is it Oct. 5? No. Never.", ["Wait...", "Is it Oct. 5?", "No.", "Never."]),
        (
            "Le rendez-vous de M. Dupont est à 14 h 30. Il a dit « oui. » Et vous ?",
            [
                "Le rendez-vous de M. Dupont est à 14 h 30.", "Il a dit « oui. »", "Et vous ?",
            ]
        ),
        ("Das Treffen ist am 3. Mai um 10 Uhr. Kommst du?", ["Das Treffen ist am 3. Mai um 10 Uhr.", "Kommst du?"]),
        ("会議は三つあります。最初は九時です。「はい。」と言いました", ["会議は三つあります。", "最初は九時です。", "「はい。」", "と言いました"]),
        ("आपकी तीन बैठकें हैं। पहली नौ बजे है।", ["आपकी तीन बैठकें हैं।", "पहली नौ बजे है।"]),
        (
            "Three meetings:\n- 9:00 Standup\n- 10:30 Design. With Paul\n\nThat is all",
            [
                "Three meetings:", "- 9:00 Standup", "- 10:30 Design.", "With Paul", "That is all",
            ]
        ),
        ("1. Open Safari\n2. Click Reload. Wait\n", ["1. Open Safari", "2. Click Reload.", "Wait"]),
        ("A line that was only\nwrapped goes on. Good.", ["A line that was only\nwrapped goes on.", "Good."]),
        ("Run this:\n```\nls -l. Now\n\nrm x\n```\nThen look.", ["Run this:", "```\nls -l. Now\n\nrm x\n```", "Then look."]),
        ("| City | Sky |\n| --- | --- |\n| Paris | grey |", ["| City | Sky |", "| --- | --- |", "| Paris | grey |"]),
        ("**Done.** The file is saved.", ["**Done.**", "The file is saved."]), ("", []), (" \n ", []), ("One", ["One"]),
    ] as [(String, [String])] {
        let (given, early) = written(text)
        check(given == sentences, "cut letter by letter: \(given)")
        check(SentenceFeed.cut(text) == sentences, "cut at once: \(SentenceFeed.cut(text))")
        check(sentences.isEmpty || early >= sentences.count - 1, "only the last sentence waits for the end: \(early) of \(sentences.count) in \(text)")
    }

    // Nothing is given while it may change.
    do {
        var feed = SentenceFeed()
        check(feed.feed("It costs 3.").isEmpty && feed.feed("It costs 3. ").isEmpty, "a full stop at the end may be a decimal point or an abbreviation")
        check(feed.feed("It costs 3.50 euros. ").isEmpty && feed.feed("It costs 3.50 euros. A") == ["It costs 3.50 euros."], "given once the next word begins")
        check(feed.feed("It costs 3.50 euros. A").isEmpty && feed.feed("It costs 3.50 euros. And more").isEmpty, "and only once")
        check(feed.finish("It costs 3.50 euros. And more.") == ["And more."] && feed.finish("It costs 3.50 euros. And more.").isEmpty, "the end is given once")
    }
    // The final text is another one: what was said is not said again, what changed is.
    do {
        var feed = SentenceFeed()
        check(feed.feed("You have two meetings. The first is at 9. The next") == ["You have two meetings.", "The first is at 9."], "two sentences said")
        check(feed.feed("Another answer. With").isEmpty, "a text that is not the same one any more waits for the end")
        let rest = feed.finish("Hello. **You have two meetings.** The first is at 10. Bye.")
        check(rest == ["Hello.", "The first is at 10.", "Bye."], "never the same sentence twice: \(rest)")
    }
    do {
        var feed = SentenceFeed()
        _ = feed.feed("  All good. S")
        check(feed.finish("All good. See you.") == ["See you."], "spaces at the start change nothing")
    }
    do {
        var feed = SentenceFeed()
        check(feed.feed("Call at 10 a.m. Mon").isEmpty && feed.feed("Call at 10 a.m. Mona ") == ["Call at 10 a.m."], "the next word decides once it is whole")
    }
}
