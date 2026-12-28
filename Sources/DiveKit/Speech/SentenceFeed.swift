import Foundation

/// Cuts an answer into sentences while it is still being written, so that Hover can say the first ones at once. A sentence is handed out
/// once, and only when nothing written after it can change it. When in doubt it waits, or leaves two sentences together: that only costs a pause.
struct SentenceFeed {
    /// What was handed out, exactly as written.
    private var taken = ""
    private var said: Set<String> = []
    private var over = false

    /// The whole text so far → the sentences that are now finished.
    mutating func feed(_ text: String) -> [String] {
        let text = Self.trimmed(text)
        // Another answer took the place of this one: its final text decides what is left to say.
        guard !over, text.hasPrefix(taken) else { return [] }
        return take(text, whole: false)
    }

    /// The text is complete → what was not handed out yet. When it is not the text that was announced, no sentence is given twice.
    mutating func finish(_ text: String) -> [String] {
        guard !over else { return [] }
        let text = Self.trimmed(text)
        if text.hasPrefix(taken) {
            defer { over = true }
            return take(text, whole: true)
        }
        over = true
        return Self.cut(text).filter { said.insert(Self.key($0)).inserted }
    }

    private mutating func take(_ text: String, whole: Bool) -> [String] {
        let characters = Array(text)
        let (pieces, end) = Self.cut(characters, from: taken.count, whole: whole)
        taken = String(characters[..<end])
        for piece in pieces { said.insert(Self.key(piece)) }
        return pieces
    }

    /// The same sentence, whatever its marks and capitals.
    static func key(_ sentence: String) -> String {
        sentence.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A long sentence as its first clause and the rest, where a reader would pause: Hover can say the first while a voice makes the other.
    /// One piece when it is short, or has no such place.
    static func opening(_ sentence: String) -> [String] {
        let text = Array(sentence)
        guard text.count >= 60 else { return [sentence] }
        for i in text.indices.dropFirst(19) {
            let after = i + 1
            guard text.count - after >= 20 else { break }
            guard wideClauses.contains(text[i]) || clauses.contains(text[i]) && text[after].isWhitespace else { continue }
            return [text[...i], text[after...]].map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return [sentence]
    }

    private static let clauses: Set<Character> = [",", ";", ":", "—", "–", "،", "؛"]
    /// Written without a space after them.
    private static let wideClauses: Set<Character> = ["、", "，", "；", "："]

    private static func trimmed(_ text: String) -> String { String(text.drop(while: \.isWhitespace)) }

    // MARK: cutting

    /// All the sentences of a complete text. Each item of a list, each row of a table and each block of code is one.
    static func cut(_ text: String) -> [String] { cut(Array(text), from: 0, whole: true).pieces }

    private static func cut(_ text: [Character], from start: Int, whole: Bool) -> (pieces: [String], end: Int) {
        var pieces: [String] = [], at = start
        while true {
            var i = at
            while i < text.count, text[i].isWhitespace { i += 1 }
            guard i < text.count, let end = isFence(text, i) ? endOfCode(text, i, whole) : endOfSentence(text, i, whole) else { return (pieces, at) }
            let piece = String(text[i..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { pieces.append(piece) }
            at = end
        }
    }

    private static func isFence(_ text: [Character], _ i: Int) -> Bool {
        i + 3 <= text.count && (text[i] == "`" || text[i] == "~") && text[i + 1] == text[i] && text[i + 2] == text[i]
    }

    /// After the line that closes the block of code opened at `start`. Nil: it is still open.
    private static func endOfCode(_ text: [Character], _ start: Int, _ whole: Bool) -> Int? {
        var i = start
        while let line = text[i...].firstIndex(where: \.isNewline) {
            i = line + 1
            while i < text.count, text[i] == " " { i += 1 }
            if isFence(text, i), text[i] == text[start] {
                let end = text[i...].firstIndex(where: \.isNewline)
                return end ?? (whole ? text.count : nil)
            }
            if i >= text.count { break }
        }
        return whole ? text.count : nil
    }

    private static func endOfSentence(_ text: [Character], _ start: Int, _ whole: Bool) -> Int? {
        var i = start
        // Two marks may still become the three of a block of code.
        if !whole, text.count - start < 3, text[start] == "`" || text[start] == "~" { return nil }
        while i < text.count {
            if text[i].isNewline {
                guard let next = text[i...].firstIndex(where: { !$0.isWhitespace }) else { return whole ? i : nil }
                // A line that goes on below in small letters was only wrapped.
                let blank = text[i..<next].filter(\.isNewline).count > 1
                if blank || !text[next].isLowercase || text[start] == "|" { return i }
                i = next
                continue
            }
            guard ends.contains(text[i]) else { i += 1; continue }
            var after = i
            while after < text.count, ends.contains(text[after]) { after += 1 }
            let marks = text[i..<after]
            after = afterClosers(text, after)
            guard after < text.count else { return whole ? after : nil }
            if marks.contains(where: { wide.contains($0) }) { return after }
            guard text[after].isWhitespace else { i = after; continue }
            if text[after].isNewline { return after }
            guard let next = text[after...].firstIndex(where: { !$0.isWhitespace }) else { return whole ? after : nil }
            if text[after..<next].contains(where: \.isNewline) { return after }
            if !text[next].isLowercase {
                guard marks.elementsEqual(["."]) else { return after }
                guard let over = ends(text, start, dot: i, next, whole) else { return nil }
                if over { return after }
            }
            i = after
        }
        return whole ? text.count : nil
    }

    private static let ends: Set<Character> = [".", "!", "?", "…", "。", "！", "？", "｡", "؟", "।", "۔"]
    /// Written without a space after them.
    private static let wide: Set<Character> = ["。", "！", "？", "｡"]
    private static let closers: Set<Character> = ["\"", "”", "’", "'", "»", ")", "]", "*", "_", "`", "」", "』", "）", "】", "〉", "》"]

    private static func afterClosers(_ text: [Character], _ from: Int) -> Int {
        var i = from
        while i < text.count, closers.contains(text[i]) { i += 1 }
        // « Oui. » : French puts a space before the mark.
        if i + 1 < text.count, " \u{A0}\u{202F}".contains(text[i]), text[i + 1] == "»" { return afterClosers(text, i + 1) }
        return i
    }

    /// Whether the full stop at `dot` ends a sentence, before a word that starts with no small letter. "Dr. Martin", "J. Dupont", "1. Open…",
    /// "3. Mai" and "10 a.m. Monday" go on. Nil: the next word is not all there, and decides.
    private static func ends(_ text: [Character], _ start: Int, dot: Int, _ next: Int, _ whole: Bool) -> Bool? {
        let from = text[start..<dot].lastIndex { $0.isWhitespace }.map { $0 + 1 } ?? start
        let word = String(text[from..<dot]).trimmingCharacters(in: opening).lowercased()
        let following = text[next...].prefix { !$0.isWhitespace && !$0.isPunctuation }
        func continues(_ words: Set<String>) -> Bool? {
            !whole && following.endIndex == text.count ? nil : words.contains(String(following).lowercased())
        }
        if !word.isEmpty, word.allSatisfy(\.isNumber) {
            let lineStart = text[start..<from].lastIndex(where: \.isNewline).map { $0 + 1 } ?? start
            if word.count <= 3, text[lineStart..<from].allSatisfy({ $0.isWhitespace || opens.contains($0) }) { return false }
            let before = String(text[start..<from]).split(separator: " ").last?.lowercased() ?? ""
            if word.count > 2 { return true }
            return beforeOrdinals.contains(before) ? false : continues(ordinalMonths).map { !$0 }
        }
        if word.count == 1 { return false }
        let letters = word.split(separator: ".", omittingEmptySubsequences: false)
        if letters.count > 1, letters.allSatisfy({ $0.count == 1 }) {
            guard ["a.m", "p.m"].contains(word) else { return false }
            return continues(afterTimes).map { !$0 }
        }
        if beforeNames.contains(word) { return false }
        return !(beforeNumbers.contains(word) && text[next].isNumber)
    }

    private static let opening = CharacterSet(charactersIn: "([{\"“”«‘’'*_`¿¡-–—")
    private static let opens: Set<Character> = ["*", "_", ">", "#", "-"]
    private static func list(_ words: String) -> Set<String> { Set(words.split(separator: " ").map(String.init)) }
    private static let beforeNames = list(
        "mr mrs ms dr prof st ste mt jr sr gen col sgt capt lt rev hon messrs inc ltd co corp vs cf approx dept est al ave blvd rd apt ext "
            + "mme mmes mlle mlles mm bd av hr fr hrn str bzw ca inkl evtl ggf vgl sra srta ud uds sig sigg dott avv ing dhr mevr drs bijv ul")
    private static let beforeNumbers = list(
        "no nos nr n° num fig art vol p pp ch chap sec tel tél min max ver v jan feb febr mar apr jun jul aug sep sept oct okt nov dec dez "
            + "janv févr avr juil déc mon tue wed thu fri sat sun kl")
    /// A day is a number with a full stop in German: "am 3. Mai".
    private static let ordinalMonths = list(
        "januar jänner februar märz april mai juni juli august september oktober november dezember")
    private static let beforeOrdinals = list("der die das den dem des am im vom zum zur bis ab seit beim")
    private static let afterTimes = list(
        "monday tuesday wednesday thursday friday saturday sunday january february march april may june july august september october november "
            + "december pacific eastern central mountain gmt utc est edt cst cdt mst mdt pst pdt pt et ct cet cest bst")
}
