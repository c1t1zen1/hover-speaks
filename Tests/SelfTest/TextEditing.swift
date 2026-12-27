import Foundation
@testable import DiveKit

// MARK: where a write lands in a text that already has the cursor

/// A text as an app holds it: a click puts the cursor at the letter under the point, typing goes to the cursor.
private struct Note {
    var text: String
    var selection: NSRange
    static let letter = CGSize(width: 8, height: 20)

    /// Where a letter is on the screen, one line after the other.
    func place(_ index: Int) -> CGPoint {
        let before = (text as NSString).substring(to: index).components(separatedBy: "\n")
        return CGPoint(x: 100 + CGFloat(before.last!.count) * Self.letter.width, y: 100 + CGFloat(before.count - 1) * Self.letter.height + 10)
    }
    var bounds: CGRect {
        let start = place(selection.location), end = place(NSMaxRange(selection))
        return CGRect(x: start.x, y: start.y - 10, width: abs(end.x - start.x), height: end.y - start.y + Self.letter.height)
    }
    mutating func click(_ point: CGPoint) {
        let nearest = (0...text.utf16.count).min { a, b in
            func far(_ i: Int) -> CGFloat { hypot(place(i).x - point.x, 4 * (place(i).y - point.y)) }
            return far(a) < far(b)
        }
        selection = NSRange(location: nearest!, length: 0)
    }
    mutating func type(_ words: String) {
        text = (text as NSString).replacingCharacters(in: selection, with: words)
        selection = NSRange(location: selection.location + words.utf16.count, length: 0)
    }
    var aim: CaretAim { CaretAim(length: text.utf16.count, selection: selection, bounds: bounds) }
}

func caretAimChecks() {
    // Hover puts the cursor somewhere, then scrolls: the same point is another place of the text now.
    do {
        let point = CGPoint(x: 300, y: 200)
        var trace = CaretAim.Trace()
        trace.follow(.click(x: 300, y: 200, button: .left, count: 1), pointer: point)
        trace.follow(.type("Milk"), pointer: point)
        let caret = NSRange(location: 40, length: 0)
        func verdict() -> CaretAim.Verdict { CaretAim(length: 90, selection: caret, bounds: nil, trace: trace).verdict(at: point) }
        check(trace == .init(aim: point) && verdict() == .sameAim, "the next line follows the last one")
        trace.follow(.scroll(x: 300, y: 200, direction: .down, notches: 3), pointer: point)
        check(verdict() == .click, "after a scroll the click puts the cursor there again")
        trace.follow(.press(keys: ["cmd", "a"], count: 1), pointer: point)
        trace.follow(.scrollBy(dy: 100, dx: 0), pointer: point)
        check(trace == .init(selects: true), "what is selected stays so")
    }
    let milk = "Milk\nBread\nEggs"
    func at(_ words: String, in text: String, length: Int = 0) -> NSRange {
        NSRange(location: NSMaxRange((text as NSString).range(of: words)), length: length)
    }
    // The bug: "add butter after Bread", with the cursor left at the end. The click was dropped, the word went to the end, and the
    // check, made from that same cursor, called it right.
    var note = Note(text: milk, selection: at("Eggs", in: milk))
    let old = note.selection, target = note.place(at("Bread", in: milk).location)
    check(note.aim.verdict(at: target) == .click, "a click at another place of the text moves the cursor there")
    if note.aim.verdict(at: target).clicks { note.click(target) }
    let evidence = WriteEvidence(before: note.text, text: ", butter", mode: .insert, selection: note.selection)
    let stale = WriteEvidence(before: note.text, text: ", butter", mode: .insert, selection: old)
    note.type(", butter")
    check(note.text == "Milk\nBread, butter\nEggs", "the words land where Holo pointed: \(note.text)")
    check(evidence.status(after: note.text, sameTarget: true) == .matched, "the check starts from the cursor after the click")
    check(stale.status(after: note.text, sameTarget: true) == .mismatch, "the cursor from before the click proves nothing")

    // What the click was left out for: a double-click on a word, or cmd+a, then a write at the same place.
    note = Note(text: "Meet on Tuesday at noon", selection: NSRange(location: 8, length: 7))
    note.selection.length = 7
    check(note.aim.verdict(at: note.place(11)) == .selection, "the selected word is replaced, not added to")
    note.type("Friday")
    check(note.text == "Meet on Friday at noon", "in place: \(note.text)")
    var all = CaretAim(length: 23, selection: NSRange(location: 0, length: 23), trace: .init(selects: true))
    check(all.verdict(at: CGPoint(x: 400, y: 300)) == .selection, "all that Hover selected is replaced, wherever Holo points in the field")
    all.trace.selects = false
    check(all.verdict(at: CGPoint(x: 400, y: 300)) == .click, "all that the user had selected is not wiped out by an insertion")
    var word = CaretAim(length: 23, selection: NSRange(location: 8, length: 7), trace: .init(selects: true))
    check(word.verdict(at: .zero) == .selection, "the app does not say where Hover's selection is: it stays")
    word.trace.selects = false
    check(word.verdict(at: .zero) == .click, "nor where the user's is: a click takes nothing away")
    word.bounds = CGRect(x: 100, y: 100, width: 60, height: 18)
    check(word.verdict(at: CGPoint(x: 130, y: 110)) == .selection, "the words the user selected are replaced")
    check(word.verdict(at: CGPoint(x: 130, y: 170)) == .click, "a place outside them is another place")

    // A field that the click would close, an empty one whose example text goes away, a whole text to replace.
    check(CaretAim(wholeField: true, length: 5).verdict(at: .zero) == .wholeField, "a field of one line, or a whole text, needs no click")
    check(CaretAim(length: 0, selection: NSRange(location: 0, length: 0)).verdict(at: .zero) == .empty, "an empty text has one place")
    // Going on where the cursor is.
    var going = CaretAim(length: 9, selection: NSRange(location: 4, length: 0), trace: .init(aim: CGPoint(x: 300, y: 400)))
    check(going.verdict(at: CGPoint(x: 302, y: 398)) == .sameAim, "the same point as for the last write names the text: the words follow")
    check(going.verdict(at: CGPoint(x: 300, y: 420)) == .click, "one line lower is another place")
    going.trace = .init()
    check(going.verdict(at: CGPoint(x: 302, y: 398)) == .click, "an app that says nothing about its cursor gets the click")
    going.bounds = CGRect(x: 300, y: 390, width: 1, height: 18)
    check(going.verdict(at: CGPoint(x: 302, y: 398)) == .sameCaret && going.verdict(at: CGPoint(x: 312, y: 398)) == .click, "the cursor is there already")
    going.asked = true
    check(going.verdict(at: CGPoint(x: 600, y: 600)) == .asked, "the user asked for their cursor")
    for request in ["Write the date where my cursor is", "Keep writing", "continue le texte", "écris la date là où est le curseur", "continue the sentence"] {
        check(CaretAim.atCursor(request), "at the cursor: \(request)")
    }
    for request in ["Add butter after Bread", "Continue the text after the second paragraph", "Write a note", "Keep the title", "continue"] {
        check(!CaretAim.atCursor(request), "not at the cursor: \(request)")
    }
}

// MARK: a slow app is not a control that is gone

func controlSightChecks() {
    func goes(_ sight: ControlSight, _ same: Bool?, strict: Bool = false) -> Bool { sight.decision(looksSame: same, strict: strict) == .click }
    for strict in [true, false] {
        for same in [nil, true, false] as [Bool?] {
            check(goes(.same, same, strict: strict), "the control Hover chose is clicked")
            check(!goes(.different, same, strict: strict) && !goes(.gone, same, strict: strict), "a control that changed or left is not, whatever the picture")
        }
    }
    check(goes(.slow, true), "no answer in time, and the target looks as it did: the click goes")
    check(!goes(.slow, false) && !goes(.slow, nil), "not when the picture changed, or when there is none")
    check([nil, true, false].allSatisfy { !goes(.slow, $0, strict: true) }, "a send, a delete or an order is not clicked on its looks")
    let told = Set(
        [ControlSight.gone, .slow].flatMap { sight in [true, false].map { sight.decision(looksSame: false, strict: $0) } }.map { "\($0)" })
    check(told.count == 3, "Holo is told which it was: \(told.sorted())")
    typealias S = ControlSight
    check(S.needsIdentity(risky: true, mayMatter: false, judgedHarmless: true), "a risky name needs the control even when Holo sees no harm")
    check(S.needsIdentity(risky: false, mayMatter: true, judgedHarmless: false), "so does an icon that nobody could judge")
    check(
        !S.needsIdentity(risky: false, mayMatter: true, judgedHarmless: true) && !S.needsIdentity(risky: false, mayMatter: false, judgedHarmless: false),
        "a plain click does not")
    check(S.allCases.map(\.event) == ["controlSame", "controlDifferent", "controlGone", "controlSlow"], "one event for each in the log, without a name")
    check(S.patience <= 0.6, "a click never waits long")
}

// MARK: edit_text: the part of a text that changes

func textEditChecks() {
    /// The text after the edit, or what Holo is told.
    func edit(_ value: String, _ find: String? = nil, _ part: TextEdit.Part? = nil, _ insert: TextEdit.Insert? = nil, to text: String, selected: NSRange? = nil)
        -> String
    {
        switch TextEdit(find: find, part: part, insert: insert, text: text).change(in: value, selection: selected) {
        case .success(let change):
            check(change.reversed.after == value, "“\(change.after)” can be taken back")
            return change.after
        case .failure(let problem): return "✗ " + problem.message
        }
    }
    func same(_ got: String, _ expected: String, _ what: String) { check(got == expected, "\(what): “\(got)”, expected “\(expected)”") }
    func refused(_ got: String, _ holds: String, _ what: String) { check(got.hasPrefix("✗ ") && got.contains(holds), "\(what): “\(got)”") }

    // Words.
    same(edit("Meet on Tuesday at noon", "Tuesday", to: "Friday"), "Meet on Friday at noon", "a word")
    same(edit("Meet on Tuesday at noon", "tuesday", to: "friday"), "Meet on Friday at noon", "in another case")
    same(edit("TUESDAY", "Tuesday", to: "Friday"), "FRIDAY", "in capitals")
    same(edit("The start of the art", "art", to: "craft"), "The start of the craft", "whole words first")
    same(edit("Two colours", "colour", to: "color"), "Two colors", "then inside a word")
    same(edit("I don’t know", "don't know", to: "don't care"), "I don’t care", "the same apostrophe, and the text keeps its own")
    same(edit("He said “hello” to me", "\"hello\"", to: "\"goodbye\""), "He said “goodbye” to me", "the same quotes")
    same(edit("10\u{202F}000 €", "10 000", to: "12 000"), "12\u{202F}000 €", "the same spaces")
    same(edit("Rendez-vous à l’école mardi", "à l'école", to: "au parc"), "Rendez-vous au parc mardi", "French")
    same(edit("🎉 Party 🎧 on Tuesday 🎂", "Tuesday", to: "Friday"), "🎉 Party 🎧 on Friday 🎂", "after signs of two units")
    same(edit("Cafe\u{301} on Tuesday", "Café", to: "Bar"), "Bar on Tuesday", "an accent in two parts")
    same(edit("来週火曜日に会いましょう", "火曜日", to: "金曜日"), "来週金曜日に会いましょう", "Japanese has no spaces")
    same(edit("Wait… what", "Wait... what", to: "Wait… who"), "Wait… who", "three dots read on a picture")
    same(edit("one two\nthree four", "two three", to: "2 3"), "one 2\n3 four", "a line break stays where it was")
    same(edit("one two\nthree", "two three", to: "two three four"), "one two\nthree four", "also when words are added")
    same(edit("one two\nthree", "two\nthree", to: "two three"), "one two three", "unless Holo asks to join the lines")
    same(edit("Hello", "hello", to: "Hello"), "✗ The text already says that. Nothing changed.", "nothing to do")
    // Only what differs is replaced, so the rest keeps its looks.
    if case .success(let change) = TextEdit(find: "on Tuesday at noon", text: "on Friday at noon").change(in: "Meet on Tuesday at noon", selection: nil) {
        check(change.old == "Tuesday" && change.text == "Friday" && change.range == NSRange(location: 8, length: 7), "one word of four: \(change)")
        check(change.told == "“Meet on Tuesday at noon” is now “Meet on Friday at noon”", change.told)
    } else {
        check(false, "one word of four")
    }

    // Several places, or none.
    let twice = "Tuesday: dentist. Wednesday: lunch. Next Tuesday: dentist again."
    refused(edit(twice, "Tuesday", to: "Friday"), "is there 2 times. Nothing changed. 1. “Tuesday: dentist.", "two places")
    refused(edit(twice, "Tuesday", to: "Friday"), "2. “…", "what is around each")
    same(edit(twice, "Next Tuesday", to: "Next Friday"), "Tuesday: dentist. Wednesday: lunch. Next Friday: dentist again.", "more words tell which")
    refused(edit("Meet on Tuesday", "Monday", to: "Friday"), "“Monday” is not in the text", "words that are not there")
    refused(edit("", "Monday", to: "Friday"), "reads as empty", "a text that cannot be read")
    check(edit("Meet on Tuesday", "Meat on Tuesday", to: "x").hasPrefix("✗ "), "nothing is guessed")

    // Deleting takes one of the two spaces along.
    same(edit("Meet on Tuesday at noon", "on Tuesday", to: ""), "Meet at noon", "between two words")
    same(edit("Meet on Tuesday.", "on Tuesday", to: ""), "Meet.", "before a dot")
    same(edit("Hello there", "Hello", to: ""), "there", "at the start")
    same(edit("Hello there", "there", to: ""), "Hello", "at the end")
    same(edit("Milk\nBread\nEggs", "Bread", to: ""), "Milk\nEggs", "a whole line")
    same(edit("Milk\nEggs", "Eggs", to: ""), "Milk", "the last line")
    same(edit("Meet on Tuesday at noon", "on Tuesday at", to: "at"), "Meet at noon", "by the words around")

    // Inserting adds the spaces that are missing.
    same(edit("Meet on Tuesday at noon", "Tuesday", nil, .after, to: "morning"), "Meet on Tuesday morning at noon", "after a word")
    same(edit("Meet on Tuesday at noon", "Tuesday", nil, .after, to: " morning"), "Meet on Tuesday morning at noon", "a space that is there already")
    same(edit("A good day", "good", nil, .before, to: "very"), "A very good day", "before a word")
    same(edit("Meet on Tuesday.", "Tuesday", nil, .after, to: ", 5 May"), "Meet on Tuesday, 5 May.", "no space before a comma")
    same(edit("See you.", nil, .lastSentence, .after, to: "Bring water."), "See you. Bring water.", "a sentence after the last one")
    same(edit("Milk\nBread", nil, .lastLine, .after, to: "Eggs"), "Milk\nBread\nEggs", "a line after the last one")
    same(edit("Milk\nBread\n", nil, .lastLine, .before, to: "Eggs"), "Milk\nEggs\nBread\n", "a line before it")
    same(edit("One.\n\nTwo.", nil, .lastParagraph, .after, to: "Three."), "One.\n\nTwo.\n\nThree.", "a paragraph")
    same(edit("Hello world", nil, .selection, .after, to: "big", selected: NSRange(location: 5, length: 0)), "Hello big world", "at the cursor")

    // The last word, sentence, line, paragraph.
    same(edit("See you on Tuesday.", nil, .lastWord, to: "Friday"), "See you on Friday.", "the last word, not its dot")
    same(edit("See you on Tuesday.  \n", nil, .lastWord, to: ""), "See you on.  \n", "deleted")
    same(edit("On va à l’école", nil, .lastWord, to: "arrivée"), "On va à l’arrivée", "after an elision")
    let mail = "Hi Dr. Smith. I will be late, e.g. at 10.30. Can you wait? Thanks a lot!"
    same(edit(mail, nil, .lastSentence, to: ""), "Hi Dr. Smith. I will be late, e.g. at 10.30. Can you wait?", "the last sentence")
    same(edit("Hi. I met Dr. Smith at 10.30 today", nil, .lastSentence, to: "Bye."), "Hi. Bye.", "a dot in a title or a number ends nothing")
    same(edit("First line.\nOne. “Two?” she said. ", nil, .lastSentence, to: ""), "First line.\nOne. “Two?” ", "the line break stays")
    same(edit("終わりです。ありがとう。", nil, .lastSentence, to: ""), "終わりです。", "Japanese")
    same(edit("Milk\nBread\nEggs\n", nil, .lastLine, to: ""), "Milk\nBread\n", "the last line")
    same(edit("Milk\nBread", nil, .lastLine, to: "Rice"), "Milk\nRice", "replaced")
    let long = String(repeating: "A sentence of this note goes on. ", count: 6)
    refused(edit("Title\n" + long, nil, .lastLine, to: ""), "whole paragraph", "a line that fills the screen is not deleted by mistake")
    same(edit("One.\n\nTwo\nlines.\n", nil, .lastParagraph, to: ""), "One.\n", "a paragraph between empty lines")
    same(edit("One.\nTwo.", nil, .lastParagraph, to: ""), "One.", "a paragraph without them")
    same(edit("One.\n\nTwo\nlines.", nil, .lastParagraph, to: "Three."), "One.\n\nThree.", "replaced")
    refused(edit(" \n", nil, .lastWord, to: ""), "reads as empty", "nothing to find")

    // The selection.
    same(
        edit("🎧 Meet on Tuesday", nil, .selection, to: "Friday", selected: NSRange(location: 11, length: 7)), "🎧 Meet on Friday",
        "the selection, in UTF-16 units")
    refused(edit("Meet", nil, .selection, to: "x", selected: NSRange(location: 2, length: 0)), "Nothing is selected", "no selection")
    refused(edit("Meet", nil, .selection, to: "x"), "does not say", "an app that does not tell")

    // What Holo sends, and the command line it becomes.
    func read(_ args: [String: Any]) -> TextEdit? { try? TextEdit.read(args).get() }
    check(read(["find": "Tuesday", "text": "Friday"]) == TextEdit(find: "Tuesday", text: "Friday"), "the smallest call")
    check(read(["find": "", "part": "last_word", "insert": "", "text": ""]) == TextEdit(part: .lastWord, text: ""), "empty arguments are none")
    check(read(["find": "Tuesday", "part": "selection", "text": "x"]) == TextEdit(find: "Tuesday", text: "x"), "the words win over the place")
    for args in [
        ["text": "x"], ["find": "x"], ["part": "first_word", "text": "x"], ["find": "x", "insert": "after", "text": ""],
        ["find": "x", "insert": "in", "text": "y"],
    ] {
        check(read(args) == nil, "refused: \(args)")
    }
    let odd = TextEdit(find: "a/b\"c\\n", insert: .before, text: "1. - \n> é 🎧")
    check(!odd.line.contains("\n") && TextEdit(json: String(odd.line.dropFirst("edittext ".count))) == odd, "the line holds any text: \(odd.line)")

    // What changed between two texts, for undo.
    let change = TextEdit.Change.between("Milk\nBread\nEggs", "Milk\nBread, butter\nEggs")
    check(
        change?.range == NSRange(location: 10, length: 0) && change?.text == ", butter" && change?.reversed.after == "Milk\nBread\nEggs",
        "what was added: \(String(describing: change))")
    check(TextEdit.Change.between("a", "a") == nil && TextEdit.Change.between("", "🎧")?.reversed.after == "", "nothing, and all")
    check(TextEdit.around(NSRange(location: 30, length: 2), in: String(repeating: "🎧", count: 40)).hasPrefix("“…🎧"), "no sign is cut in two")
}

// MARK: "undo that"

/// A line of its own brings its line break with it, which can send what is written.
func lineOfItsOwnChecks() {
    for (edit, breaks) in [
        (TextEdit(part: .lastLine, insert: .after, text: "Bye"), true), (TextEdit(part: .lastParagraph, insert: .before, text: "Bye"), true),
        (TextEdit(find: "Hi", text: "Hi\nBye"), true), (TextEdit(part: .lastLine, text: "Bye"), false),
        (TextEdit(find: "Hi", insert: .after, text: "Bye"), false),
        (TextEdit(part: .lastSentence, insert: .after, text: "Bye"), false),
    ] { check(edit.breaksLine == breaks, "\(edit.line) \(breaks ? "breaks" : "breaks no") line") }
}

func undoRuleChecks() {
    typealias Rule = UndoRule
    func plan(_ change: Rule.Change, holds: Bool = false, inFront: Bool = true, typed: Bool = false, changed: Bool = false) -> Rule.Plan {
        Rule(change: change, holds: holds, inFront: inFront, typedSince: typed, changedSince: changed).plan
    }
    // Dictated or pasted with the mouse: no key was seen, and ⌘Z would take back the user's words, not Hover's.
    check(plan(.text, changed: true) == .refuse(.changed), "nor words that came into the text without a key")
    check(plan(.text, holds: true, changed: true) == .restore, "what Hover left is what it left")
    check(
        Rule.isUndo(["cmd", "z"]) && Rule.isUndo(["Command", "Z"]) && !Rule.isUndo(["cmd", "shift", "z"]) && !Rule.isUndo(["z"]), "⌘Z pressed by Hover itself")
    check(plan(.text, holds: true) == .restore, "words that Hover changed come back")
    check(plan(.text, holds: true, inFront: false, typed: true) == .restore, "wherever the user is, as long as the text is what Hover left")
    check(plan(.text) == .press && plan(.keys) == .press, "else ⌘Z, once")
    check(plan(.text, typed: true) == .refuse(.typed) && plan(.keys, typed: true) == .refuse(.typed), "never the user's own typing")
    check(plan(.keys, inFront: false) == .refuse(.elsewhere) && plan(.text, inFront: false) == .refuse(.elsewhere), "nor in another app")
    check(plan(.keys, holds: true) == .press, "a text that was not read cannot be put back")
    for effect in [.send, .delete, .buy, .publish, .call, .other, nil] as [Rule.Effect?] {
        check(plan(.final(effect), holds: true) == .refuse(.final(effect)), "what is sent, deleted or bought stays so")
    }
    check(
        plan(.nothing) == .refuse(.nothing) && plan(.other) == .refuse(.other) && plan(.background) == .refuse(.background), "nothing, a click, the background")

    for keys in [["cmd", "v"], ["cmd", "x"], ["cmd", "b"], ["delete"], ["alt", "backspace"], ["cmd", "shift", "z"]] {
        check(Rule.reads(keys) == .edits, "edits: \(keys)")
    }
    for keys in [["left"], ["shift", "right"], ["cmd", "c"], ["cmd", "a"], ["Command", "S"], ["escape"], ["cmd", "up"]] {
        check(Rule.reads(keys) == .looks, "changes nothing: \(keys)")
    }
    for keys in [["return"], ["e"], ["cmd", "w"], ["cmd", "z"], ["cmd", "n"], ["ctrl", "k"], ["space"], ["cmd", "return"]] {
        check(Rule.reads(keys) == .acts, "does something else: \(keys)")
    }

    check(Rule.restored(old: "Tuesday", new: "Friday", app: "Notes", french: false) == "I put back “Tuesday” in place of “Friday” in Notes.", "a word replaced")
    check(Rule.restored(old: "", new: " morning", app: "Notes", french: true) == "J’ai retiré « morning » dans Notes.", "words added")
    check(Rule.restored(old: "A\nB", new: "", app: nil, french: false) == "I put “A B” back.", "words deleted")
    let refusals: [Rule.Refusal] = [
        .nothing, .final(.send), .final(.delete), .final(.buy), .final(.publish), .final(.call), .final(.other), .final(nil), .typed, .changed, .elsewhere,
        .other,
        .background,
    ]
    for french in [true, false] {
        let told = refusals.map { Rule.told($0, app: "Mail", french: french) }
        // The two last effects are told alike.
        check(Set(told).count == refusals.count - 1 && told.allSatisfy { !$0.contains("?") && $0.count < 130 }, "each refusal says why: \(told)")
    }

    // Keys that select, for an app that takes no other order.
    let text = "🎉 Meet on Tuesday at noon"
    func keys(_ words: String, from cursor: Int?) -> KeySelection? {
        KeySelection((text as NSString).range(of: words), in: text, from: cursor.map { NSRange(location: $0, length: 0) })
    }
    let last = keys("noon", from: nil)
    check(last?.end == "down" && last?.moves.count == 0 && last?.extends.key == "left" && last?.extends.count == 4, "from the end: \(String(describing: last))")
    let first = keys("Meet", from: nil)
    check(
        first?.end == "up" && first?.moves.count == 2 && first?.moves.key == "right" && first?.extends.count == 4,
        "an emoji is one key: \(String(describing: first))")
    let near = keys("Tuesday", from: 11)
    check(
        near?.end == nil && near?.moves.count == 0 && near?.extends.key == "right" && near?.extends.count == 7, "from the cursor: \(String(describing: near))")
    let far = String(repeating: "word ", count: 100)
    check(KeySelection(NSRange(location: 250, length: 4), in: far, from: nil) == nil, "too far for keys")
    check(KeySelection(NSRange(location: 900, length: 4), in: far, from: nil) == nil, "outside the text")
}

// MARK: the name of a control in Holo's words

func controlNameChecks() {
    func moves(_ said: String, _ name: String) -> Bool { ControlName.fits(said, name, there: false) }
    for (said, name) in [
        ("the blue Compose button at the top right", "Compose"), ("Compose", "Compose"), ("compose button", "COMPOSE"), ("Réglages", "Reglages"),
        ("the Settings… link", "Settings"), ("“New Note” icon in the toolbar", "New note"), ("Don't Allow button", "Don’t Allow"),
        ("Sign in button", "Sign in"), ("Continue with Google button", "Continue with Google"), ("the small round Mute icon, bottom left corner", "Mute"),
        ("le bouton bleu Réessayer en bas à droite", "Réessayer"), ("Main menu button", "Main menu"), ("Search field at the top of the page", "Search"),
        ("Menu", "Menu"),
    ] { check(moves(said, name), "“\(said)” is “\(name)”") }
    // The names around it, a part of it, one of several: the click stays where Holo aimed.
    for (said, name) in [
        ("Save Draft button", "Save"), ("Save button", "Save Draft"), ("Next chapter", "Previous chapter"), ("Delete all", "Delete"),
        ("The ⋯ button next to Message", "Message"), ("icon in the Settings window", "Settings"), ("the second Reply button", "Reply"),
        ("Reply button in Karim's email", "Reply"), ("the button on the left", "Left"), ("the blue Compose button", "Blue"), ("menu button", "Menu"),
        ("blue button", "Button"), ("Play button, not Pause", "Play"), ("Close the tab", "Tab"), ("x button", "x"), ("", "Compose"), ("Compose", ""),
        ("Chapter Next", "Next Chapter"), ("Notes from today", "Notes"), ("Turn on notifications", "Notifications"), ("Unmute button", "Mute"),
    ] { check(!moves(said, name), "“\(said)” is not “\(name)”") }
    check(ControlName.fits("Reply button in Karim's email", "Reply", there: true), "under Holo's own point, the place needs no proof")
    check(
        !ControlName.fits("Save Draft button", "Save", there: true) && !ControlName.fits("The button next to Message", "Message", there: true)
            && !ControlName.fits("the second Reply button", "Reply", there: true), "another name is another control there too")

    // What Holo wrote of small buttons on a test page: the name first, then the control in its own words. Known only right beside its point.
    for (said, name) in [
        ("Yellow Camera button - the small square icon next to the text \"Yellow Camera\"", "Yellow Camera"),
        ("Bronze Helmet button - 9px left and 2px up from last position based on \"9 px right, 2 px down of the nearest button\" feedback", "Bronze Helmet"),
        ("Golden Bridge button (small black square, 2px right and 3px down from previous)", "Golden Bridge"),
        ("Sunny Kettle small black square button icon", "Sunny Kettle"), ("the small round button labelled “Orange Basket”, at the top", "Orange Basket"),
        ("Blue Lagoon button (dark square)", "Blue Lagoon"), ("New Tab button in the toolbar", "New Tab"), ("Compose", "Compose"),
        ("Reply button in Karim's email", "Reply"),
    ] { check(ControlName.opens(said, name), "“\(said)” begins with “\(name)”") }
    for (said, name) in [
        ("Save Draft button", "Save"), ("The ⋯ button next to Message", "Message"), ("icon next to the text \"Save\"", "Save"), ("New tab button", "New"),
        ("the blue button", "Blue"), ("Next chapter button", "Previous chapter"), ("button labelled Save Draft", "Save"), ("Unmute button", "Mute"),
        ("", "Compose"), ("Compose button", ""), ("x button", "x"), ("the second Reply button", "Reply"), ("Notes from today", "Notes"),
    ] { check(!ControlName.opens(said, name), "“\(said)” does not begin with “\(name)”") }
    for (said, name) in [("Close tab group", "Close"), ("Gmail tab close button", "Gmail"), ("New tab button", "New"), ("Save item as template", "Save")] {
        check(!ControlName.opens(said, name), "“\(said)” is another control than “\(name)”")
    }
    check(ControlName.opens("Gmail tab at the top", "Gmail") && ControlName.opens("Gmail tab", "Gmail"), "a kind, then a place")
    let page = CGRect(x: 1000, y: 0, width: 1000, height: 800), near = CGRect(x: 1050, y: 400, width: 10, height: 10), far = near.offsetBy(dx: 900, dy: 0)
    for said in ["Save button at the right", "Save button on the right of the page", "Save, right side", "Save button in the right of the window"] {
        check(ControlName.misplaced(said, near, in: page) && !ControlName.misplaced(said, far, in: page), "a place in the window: \(said)")
    }
    for said in ["Save button (2px right and 3px down from previous)", "Save button, 12 px right", "Save button, right of the text “Save”", "Save"] {
        check(!ControlName.misplaced(said, near, in: page), "no place in the window: \(said)")
    }
    check(!ControlName.misplaced("the small square to the left of its label", far, in: page), "beside its label")
    check(ControlName.part("the dropdown arrow of the Paste button", of: "Paste"), "the arrow of a split button is not its middle")
    check(ControlName.part("Gmail tab close button", of: "Gmail"), "nor is the cross of a tab")
    check(!ControlName.part("Close button, small", of: "Close") && !ControlName.part("Golden Bridge button (black square)", of: "Golden Bridge"), "the control")

    let window = CGRect(x: 100, y: 100, width: 1000, height: 800)
    let corner = CGRect(x: 1050, y: 110, width: 40, height: 20)
    check(!ControlName.misplaced("Compose button at the top right", corner, in: window), "at its place")
    check(
        ControlName.misplaced("Compose button at the bottom", corner, in: window) && ControlName.misplaced("the Compose icon on the left", corner, in: window),
        "at the other end")
    check(!ControlName.misplaced("at the top of the dialog", CGRect(x: 500, y: 480, width: 40, height: 20), in: window), "the top of something else")
    check(!ControlName.misplaced("top", corner, in: .zero), "a window that is not known")
}
