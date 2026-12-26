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
