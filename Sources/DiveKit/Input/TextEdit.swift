import Foundation

/// A change to a part of a text, as Holo asks for it (`edit_text`): which words, and what comes there.
///
/// The part is found in the field's own text, never on the picture, and only one place may fit: with two, nothing changes and Holo is
/// told what is around each. Everything here is counted in UTF-16 units, as Accessibility does.
public struct TextEdit: Codable, Equatable, Sendable {
    enum Part: String, CaseIterable, Codable, Sendable {
        case selection
        case lastWord = "last_word"
        case lastSentence = "last_sentence"
        case lastLine = "last_line"
        case lastParagraph = "last_paragraph"
    }
    enum Insert: String, CaseIterable, Codable, Sendable { case before, after }

    /// The words, as they are in the text.
    var find: String?
    /// The place, when it is not given by its words.
    var part: Part?
    /// The text goes before or after that place. Nil: it takes its place.
    var insert: Insert?
    /// Empty: the words are deleted.
    var text: String

    /// The new words may bring a line break: their own, or the one that puts them on a line apart. Typed, it is a Return.
    var breaksLine: Bool { text.contains(where: \.isNewline) || insert != nil && (part == .lastLine || part == .lastParagraph) }

    /// Why nothing was changed, for Holo.
    struct Problem: Error, Equatable, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    // MARK: from Holo to the executor

    /// What Holo sent. It may fill an optional argument with an empty text.
    static func read(_ args: [String: Any]) -> Result<Self, Problem> {
        func string(_ key: String) -> String? { (args[key] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        func fail(_ message: String) -> Result<Self, Problem> { .failure(Problem(message: message)) }
        let find = string("find"), named = string("part")?.lowercased(), side = string("insert")?.lowercased()
        let part = named.flatMap(Part.init)
        if named != nil, part == nil { return fail("part is one of: " + Part.allCases.map(\.rawValue).joined(separator: ", ") + ".") }
        if side != nil, side.flatMap(Insert.init) == nil { return fail("insert is before or after.") }
        // The words say more than the place.
        guard find != nil || part != nil else { return fail("edit_text needs find, the exact words to change, or part.") }
        guard let text = args["text"] as? String else { return fail("edit_text needs text: the new words, or an empty text to delete.") }
        if side != nil, text.isEmpty { return fail("insert needs the text to add.") }
        return .success(Self(find: find, part: find == nil ? part : nil, insert: side.flatMap(Insert.init), text: text))
    }

    /// One command line, and back.
    var line: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return "edittext " + ((try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
    init?(json: String) {
        guard let edit = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else { return nil }
        self = edit
    }
    init(find: String? = nil, part: Part? = nil, insert: Insert? = nil, text: String) {
        (self.find, self.part, self.insert, self.text) = (find, part, insert, text)
    }

    // MARK: the change

    /// The smallest part of a text that changes, and what comes there.
    struct Change: Equatable, Sendable {
        /// The whole text before.
        let before: String
        let range: NSRange
        let text: String

        var old: String { (before as NSString).substring(with: range) }
        var after: String { (before as NSString).replacingCharacters(in: range, with: text) }
        /// Takes it back, in the text it left.
        var reversed: Self { Self(before: after, range: NSRange(location: range.location, length: text.utf16.count), text: old) }

        /// What turned `before` into `after`. Nil when nothing did.
        static func between(_ before: String, _ after: String) -> Self? {
            guard before != after else { return nil }
            let a = Array(before), b = Array(after)
            var start = 0, end = 0
            while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
            while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
            let from = String(a[..<start]).utf16.count, old = String(a[start..<(a.count - end)])
            return Self(before: before, range: NSRange(location: from, length: old.utf16.count), text: String(b[start..<(b.count - end)]))
        }

        /// For Holo and the user: a few words around it, before and after.
        var told: String {
            let new = reversed
            return TextEdit.around(range, in: before) + " is now " + TextEdit.around(new.range, in: new.before)
        }
    }

    /// Where this edit goes in `value`, the field's text, whose selected part is `selection`.
    func change(in value: String, selection: NSRange?) -> Result<Change, Problem> {
        let letters = Letter.all(value)
        func fail(_ message: String) -> Result<Change, Problem> { .failure(Problem(message: message)) }
        var place: Range<Int>, new = text
        if let find {
            let (found, exact) = Self.places(of: find, in: letters)
            let quoted = "“\(Self.short(find, 60))”"
            guard let first = found.first else {
                return fail(
                    value.isEmpty
                        ? "This field reads as empty: nothing to change. " + Self.byHand
                        : "\(quoted) is not in the text. Nothing changed. Copy the words exactly as they are on the screen, or use part.")
            }
            guard found.count == 1 else {
                let around = found.prefix(5).enumerated().map { i, p in "\(i + 1). " + Self.around(Self.units(p, letters), in: value) }.joined(separator: " ")
                return fail(
                    "\(quoted) is there \(found.count) times. Nothing changed. \(around)\(found.count > 5 ? " …" : "") "
                        + "Call edit_text again with more of the words around the right one in find, and the same words in text. If you cannot tell which one the user means, ask."
                )
            }
            place = first
            if !exact { new = Self.cased(new, as: letters[place], asked: find) }
        } else {
            switch part.map({ Self.place($0, in: letters, selection: selection, inserts: insert != nil) }) {
            case .success(let found)?: place = found
            case .failure(let problem)?: return .failure(problem)
            case nil: return fail("edit_text needs find or part.")
            }
        }
        if let insert {
            let at = insert == .before ? place.lowerBound : place.upperBound
            let gap = part == .lastLine ? "\n" : part == .lastParagraph ? Self.blankLines(letters) ? "\n\n" : "\n" : ""
            if gap.isEmpty {
                let added = Letter.all(new)
                if at > 0, let first = added.first, Self.joins(letters, at - 1, first) { new = " " + new }
                if at < letters.count, !added.isEmpty, Self.joins(added, added.count - 1, letters[at]) { new += " " }
            } else if insert == .before {
                if !new.hasSuffix("\n") { new += gap }
            } else if !new.hasPrefix("\n") {
                new = gap + new
            }
            return .success(Change(before: value, range: NSRange(location: at < letters.count ? letters[at].start : value.utf16.count, length: 0), text: new))
        }
        if new.isEmpty {
            place = Self.tidied(place, in: letters, part: part)
            guard !place.isEmpty else { return fail("There is nothing to delete there.") }
            return .success(Change(before: value, range: Self.units(place, letters), text: ""))
        }
        // The words that stay keep their looks: only the others are replaced.
        let (kept, words) = Self.trimmed(place, in: letters, new: Letter.all(new), wraps: find.map { !$0.contains(where: \.isNewline) } ?? false)
        let range =
            kept.isEmpty
            ? NSRange(location: kept.lowerBound < letters.count ? letters[kept.lowerBound].start : value.utf16.count, length: 0) : Self.units(kept, letters)
        let change = Change(before: value, range: range, text: words.map(\.text).joined())
        guard change.after != value else { return fail("The text already says that. Nothing changed.") }
        return .success(change)
    }

    /// What Holo can do in a text that Hover cannot read.
    static let byHand =
        "Hover cannot edit part of this text by itself. Select the words on the screen instead: double-click one word, or click before the first "
        + "one and click after the last one with hold shift. Check the selection on the screenshot, then call write without x and y."

    // MARK: letters

    /// One letter as the user sees it, and where it is. Apostrophes, quotes and dashes that look alike are the same letter.
    struct Letter: Equatable, Sendable {
        /// `dense`: a script written without spaces, where a word has no edges to look for.
        enum Kind: Sendable { case word, dense, space, line, other }
        let text: String
        let key: String
        let kind: Kind
        let start: Int, end: Int
        var isGap: Bool { kind == .space || kind == .line }

        static func all(_ text: String) -> [Self] {
            var letters: [Self] = [], at = 0
            letters.reserveCapacity(text.utf16.count)
            for c in text {
                let size = c.utf16.count
                defer { at += size }
                if c == "…" {  // read on a picture, it is three dots
                    letters += Array(repeating: Self(text: "", key: ".", kind: .other, start: at, end: at + size), count: 2)
                    letters.append(Self(text: "…", key: ".", kind: .other, start: at, end: at + size))
                    continue
                }
                letters.append(Self(text: String(c), key: key(c), kind: kind(c), start: at, end: at + size))
            }
            return letters
        }
        private static func key(_ c: Character) -> String {
            switch c {
            case "’", "‘", "ʼ", "`", "´", "‛", "′": return "'"
            case "“", "”", "„", "‟", "«", "»", "″": return "\""
            case "–", "—", "‑", "‐", "−", "‒": return "-"
            default: return String(c)
            }
        }
        private static func kind(_ c: Character) -> Kind {
            if c.isNewline { return .line }
            if c.isWhitespace || c == "\u{200B}" { return .space }
            guard c.isLetter || c.isNumber, let first = c.unicodeScalars.first?.value else { return .other }
            let dense: [ClosedRange<UInt32>] = [
                0x0E00...0x0EFF, 0x1000...0x109F, 0x1100...0x11FF, 0x1780...0x17FF, 0x2E80...0xA4CF, 0xAC00...0xD7FF, 0xF900...0xFAFF, 0x20000...0x3FFFF,
            ]
            return dense.contains { $0.contains(first) } ? .dense : .word
        }
    }

    private static func units(_ place: Range<Int>, _ letters: [Letter]) -> NSRange {
        let start = letters[place.lowerBound].start
        return NSRange(location: start, length: letters[place.upperBound - 1].end - start)
    }

    // MARK: finding words

    /// Where `find` is in the text: as it is written and as whole words first, then in any case, then inside words. Several places at
    /// one of these steps are not told apart by going on. `exact`: in the same case.
    private static func places(of find: String, in letters: [Letter]) -> (places: [Range<Int>], exact: Bool) {
        var wanted: [Letter] = []
        for letter in Letter.all(find.trimmingCharacters(in: .whitespacesAndNewlines)) where !(letter.isGap && wanted.last?.isGap == true) {
            wanted.append(letter)
        }
        guard let first = wanted.first, let last = wanted.last else { return ([], true) }
        for (sameCase, words) in [(true, true), (false, true), (true, false), (false, false)] {
            let keys = wanted.map { sameCase ? $0.key : $0.key.lowercased() }
            var found: [Range<Int>] = [], i = 0
            while i < letters.count {
                guard let end = match(keys, wanted, letters, from: i, sameCase: sameCase),
                    !words
                        || !(i > 0 && letters[i - 1].kind == .word && first.kind == .word)
                            && !(end < letters.count && letters[end].kind == .word && last.kind == .word)
                else { i += 1; continue }
                found.append(i..<end)
                i = end
            }
            if !found.isEmpty { return (found, sameCase) }
        }
        return ([], true)
    }

    /// Where the words end when they start at `from`. Spaces and line breaks are alike: a line that wraps on the screen has none.
    private static func match(_ keys: [String], _ wanted: [Letter], _ letters: [Letter], from: Int, sameCase: Bool) -> Int? {
        var at = from
        for (key, letter) in zip(keys, wanted) {
            guard at < letters.count else { return nil }
            if letter.isGap {
                guard letters[at].isGap else { return nil }
                while at < letters.count, letters[at].isGap { at += 1 }
            } else {
                guard letters[at].key == key || !sameCase && letters[at].key.lowercased() == key else { return nil }
                at += 1
            }
        }
        return at
    }

    /// The new words follow the case of those they replace, when Holo wrote these in another one: "friday" for "Tuesday" is "Friday".
    private static func cased(_ new: String, as found: ArraySlice<Letter>, asked: String) -> String {
        let old = found.map(\.text).joined()
        guard old != asked, let first = new.first, let was = old.first(where: \.isLetter), let said = asked.first(where: \.isLetter) else { return new }
        if old.filter(\.isLetter).count > 1, old == old.uppercased(), asked != asked.uppercased() { return new.uppercased() }
        return was.isUppercase && !said.isUppercase ? first.uppercased() + new.dropFirst() : new
    }

    // MARK: the last word, sentence, line, paragraph

    private static func place(_ part: Part, in letters: [Letter], selection: NSRange?, inserts: Bool) -> Result<Range<Int>, Problem> {
        func fail(_ message: String) -> Result<Range<Int>, Problem> { .failure(Problem(message: message)) }
        if part == .selection {
            guard let selection else { return fail("The app does not say what is selected. " + byHand) }
            guard selection.length > 0 || inserts else { return fail("Nothing is selected in this text. Give the words in find.") }
            let start = letters.firstIndex { $0.end > selection.location } ?? letters.count
            let end = letters.firstIndex { $0.end > NSMaxRange(selection) } ?? letters.count
            return .success(start..<max(start, end))
        }
        guard let last = letters.lastIndex(where: { !$0.isGap }) else { return fail("This field reads as empty: nothing to change. " + byHand) }
        let end = last + 1
        let line = (letters[..<end].lastIndex { $0.kind == .line } ?? -1) + 1
        switch part {
        case .lastWord:
            var start = (letters[..<end].lastIndex(where: \.isGap) ?? -1) + 1, stop = end
            while stop > start, letters[stop - 1].kind == .other { stop -= 1 }
            while start < stop, letters[start].kind == .other { start += 1 }
            guard start < stop else { return fail("The text does not end with a word. Give the exact words in find.") }
            guard !letters[start..<stop].contains(where: { $0.kind == .dense }) else { return fail("Give the exact words in find.") }
            // "l'école": the word is "école".
            if let mark = letters[start..<stop].firstIndex(where: { $0.key == "'" }), mark + 1 < stop,
                ["l", "d", "j", "m", "t", "s", "n", "c", "qu"].contains(letters[start..<mark].map(\.key).joined().lowercased())
            {
                start = mark + 1
            }
            return .success(start..<stop)
        case .lastSentence:
            return .success(sentence(in: letters, from: line, to: end)..<end)
        case .lastLine:
            // One line of the text can be many on the screen, and the user means the last one of these.
            if end - line > 120, sentence(in: letters, from: line, to: end) > line {
                return fail("The last line of this text is a whole paragraph. Nothing changed. Use last_sentence or last_paragraph, or give the words in find.")
            }
            return .success(line..<end)
        default:
            guard blankLines(letters[..<end]) else { return .success(line..<end) }
            var start = line
            while start > 0 {
                let head = (letters[..<(start - 1)].lastIndex { $0.kind == .line } ?? -1) + 1
                guard letters[head..<(start - 1)].contains(where: { !$0.isGap }) else { break }
                start = head
            }
            return .success(start..<end)
        }
    }

    /// Paragraphs have empty lines between them. Otherwise each line is one.
    private static func blankLines(_ letters: some Collection<Letter>) -> Bool {
        var lines = 0
        for letter in letters.reversed().drop(while: \.isGap) {
            if letter.kind == .line { lines += 1; if lines == 2 { return true } } else if !letter.isGap { lines = 0 }
        }
        return false
    }

    /// A dot after these ends no sentence.
    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "st", "vs", "e.g", "i.e", "approx", "no", "fig", "m", "mm", "mme", "mlle", "mlles", "p", "ex", "env", "av", "bd", "cf",
    ]

    /// Where the last sentence of the line starts. A place that might only be an abbreviation counts as an end: less is changed, not more.
    private static func sentence(in letters: [Letter], from line: Int, to end: Int) -> Int {
        // The end of the last sentence is not the start of another.
        var i = end - 1
        while i > line, letters[i].kind == .other || letters[i].isGap { i -= 1 }
        while i > line {
            i -= 1
            guard [".", "!", "?", "。", "！", "？"].contains(letters[i].key) else { continue }
            var next = i + 1
            while next < end, letters[next].kind == .other, letters[next].key != "-" { next += 1 }
            let dense = ["。", "！", "？"].contains(letters[i].key)
            guard next < end, letters[next].isGap || dense else { continue }
            while next < end, letters[next].isGap { next += 1 }
            guard next < end else { continue }
            if letters[i].key == "." {
                let word = letters[line..<i].reversed().prefix { !$0.isGap }.reversed().map(\.key).joined().lowercased()
                let follows = letters[next].text
                if abbreviations.contains(word.trimmingCharacters(in: .punctuationCharacters)) || follows.first?.isLowercase == true { continue }
            }
            return next
        }
        return line
    }

    // MARK: spaces

    /// What goes with deleted words: one of the two spaces around them, or the line that would stay empty.
    private static func tidied(_ place: Range<Int>, in letters: [Letter], part: Part?) -> Range<Int> {
        guard !place.isEmpty else { return place }
        var start = place.lowerBound, end = place.upperBound
        if part == .selection { return place }
        if part == .lastParagraph { while start > 0, letters[start - 1].isGap { start -= 1 } }
        let left = start > 0 ? letters[start - 1] : nil, right = end < letters.count ? letters[end] : nil
        if left?.kind == .space, right.map({ $0.isGap || [".", ",", ";", ":", "!", "?", ")", "]", "}"].contains($0.key) }) ?? true {
            start -= 1
        } else if left?.kind != .space, left?.isGap ?? true {
            if right?.kind == .space {
                end += 1
            } else if right?.kind == .line {
                end += 1
            } else if right == nil, left != nil, part != .lastSentence {
                start -= 1
            }
        }
        return start..<end
    }

    /// Whether a space belongs between these two: words added next to others, or after the end of a sentence.
    private static func joins(_ letters: [Letter], _ last: Int, _ next: Letter) -> Bool {
        let letter = letters[last]
        guard next.kind == .word || next.kind == .other && ["(", "[", "{", "\"", "$", "€", "£", "#", "@"].contains(next.key) else { return false }
        if letter.kind == .word { return true }
        guard letter.kind == .other else { return false }
        // The same sign opens and closes a quote: it closes after a letter.
        if letter.key == "\"" { return last > 0 && !letters[last - 1].isGap }
        return [".", ",", ";", ":", "!", "?", ")", "]", "}", "%"].contains(letter.key)
    }

    /// Without the words at both ends that are already there. `wraps`: Holo gave the words as one line, so a line break among them is
    /// one that it did not see, and stays.
    private static func trimmed(_ place: Range<Int>, in letters: [Letter], new: [Letter], wraps: Bool) -> (Range<Int>, ArraySlice<Letter>) {
        var new = new
        let old = tokens(place, letters)
        var wanted = tokens(new.indices, new)
        func breaks(_ gap: ArraySlice<Letter>) -> Int { gap.filter { $0.kind == .line }.count }
        func alike(_ a: ArraySlice<Letter>, _ b: ArraySlice<Letter>) -> Bool { wraps || breaks(a) == breaks(b) }
        func same(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
            if letters[a.lowerBound].isGap, new[b.lowerBound].isGap { return alike(letters[a], new[b]) }
            return letters[a].map(\.key) == new[b].map(\.key)
        }
        // As many spaces as before: each one stays what it was, a line break or a space that does not break.
        let gaps = old.filter { letters[$0.lowerBound].isGap }
        if gaps.count == wanted.filter({ new[$0.lowerBound].isGap }).count {
            var next = gaps.makeIterator()
            new = wanted.flatMap { token -> ArraySlice<Letter> in
                guard new[token.lowerBound].isGap, let gap = next.next(), alike(letters[gap], new[token]) else { return new[token] }
                return letters[gap]
            }
            wanted = tokens(new.indices, new)
        }
        var start = 0, end = 0
        while start < min(old.count, wanted.count), same(old[start], wanted[start]) { start += 1 }
        while end < min(old.count, wanted.count) - start, same(old[old.count - 1 - end], wanted[wanted.count - 1 - end]) { end += 1 }
        func part(_ list: [Range<Int>], _ whole: Range<Int>) -> Range<Int> {
            let from = start < list.count ? list[start].lowerBound : whole.upperBound
            return from..<max(from, end > 0 ? list[list.count - end].lowerBound : whole.upperBound)
        }
        return (part(old, place), new[part(wanted, new.indices)])
    }

    /// Words, runs of spaces, and signs one by one.
    private static func tokens(_ place: Range<Int>, _ letters: [Letter]) -> [Range<Int>] {
        var tokens: [Range<Int>] = []
        for i in place {
            if let last = tokens.last, i > place.lowerBound,
                letters[i].kind == .word && letters[i - 1].kind == .word || letters[i].isGap && letters[i - 1].isGap
            {
                tokens[tokens.count - 1] = last.lowerBound..<(i + 1)
            } else {
                tokens.append(i..<(i + 1))
            }
        }
        return tokens
    }

    // MARK: what is told

    /// The words around a place, on one line.
    static func around(_ range: NSRange, in value: String, by reach: Int = 24) -> String {
        let text = value as NSString
        let from = text.rangeOfComposedCharacterSequences(for: NSRange(location: max(0, range.location - reach), length: 0)).location
        let end = min(text.length, NSMaxRange(range) + reach)
        let to = end < text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: max(0, end - 1))) : end
        let inner = short(text.substring(with: range), 80)
        let left = text.substring(with: NSRange(location: from, length: range.location - from))
        let right = text.substring(with: NSRange(location: NSMaxRange(range), length: max(0, to - NSMaxRange(range))))
        let line = (left + inner + right).components(separatedBy: .newlines).joined(separator: " ⏎ ")
        return "“" + (from > 0 ? "…" : "") + line + (to < text.length ? "…" : "") + "”"
    }

    private static func short(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : text.prefix(limit * 2 / 3) + "…" + text.suffix(limit / 3)
    }
}
