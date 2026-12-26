import Foundation

/// What Hover says aloud, from what it shows. The screen has the full text: links, code, tables and signs are not read out.
enum SpokenText {
    /// Why Hover speaks. How much of it is said depends on `Talk`.
    enum Kind: Equatable, Sendable {
        /// Waits for the user: a question before an action, a page they must deal with.
        case question
        case error
        /// The reply to a request.
        case answer
        /// The reply to a question asked beside a task.
        case aside
        case done
        /// What Hover is doing.
        case step
    }

    static func says(_ kind: Kind, at talk: Talk) -> Bool {
        switch kind {
        case .question, .error: return true
        case .answer, .aside, .done: return talk != .quiet
        case .step: return talk == .chatty
        }
    }

    // MARK: how much

    /// The sentences to say of a complete text. A question that waits for an answer is always said whole.
    static func lines(_ text: String, as kind: Kind, talk: Talk, language: String) -> [String] {
        guard says(kind, at: talk) else { return [] }
        let units = units(SentenceFeed.cut(text)), whole = kind == .question || talk == .chatty
        return said(whole ? units.flatMap(\.self) : units.prefix(2).flatMap(short), language)
    }

    /// The sentences as they are said, without those that have nothing to say.
    static func said(_ sentences: [String], _ language: String) -> [String] { sentences.map { words($0, language: language) }.filter { !$0.isEmpty } }

    /// A sentence with its list in one breath: the first few items, the screen has the others.
    static func short(_ unit: [String]) -> [String] {
        let items = unit.filter(isItem)
        guard items.count > 1 else { return unit }
        var few: [String] = []
        for item in items.prefix(5) where few.isEmpty || few.joined().count + item.count < 240 { few.append(item) }
        return unit.filter { !isItem($0) } + [few.joined(separator: "\n")]
    }

    /// The sentences of a text, each with the list it introduces: "You have three meetings:" and what they are.
    static func units(_ sentences: [String]) -> [[String]] {
        var units: [[String]] = []
        for sentence in sentences {
            let last = units.last?.last
            if isItem(sentence), let last, isItem(last) || last.hasSuffix(":") || last.hasSuffix("：") {
                units[units.count - 1].append(sentence)
            } else {
                units.append([sentence])
            }
        }
        return units
    }

    /// An item of a list, or a row of a table.
    static func isItem(_ sentence: String) -> Bool { sentence.range(of: #"^\s*(?:[-*+•◦▪‣–]\s|\d{1,3}[.)]\s|\|)"#, options: .regularExpression) != nil }

    static func asks(_ sentence: String) -> Bool { sentence.contains { "?？؟".contains($0) } }

    // MARK: words

    /// Markdown as words: "**Done**: see [the page](https://…)" → "Done: see the page". Empty when nothing in it can be said.
    static func words(_ markdown: String, language: String = "en") -> String {
        let code = Self.code(language)
        // A sign after a backslash is itself, not Markdown.
        var t = markdown.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\\*", with: "\u{E000}")
            .replacingOccurrences(of: "\\_", with: "\u{E001}")
        func replace(_ pattern: String, _ with: String) { t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        replace(#"(?s)(?:```|~~~).*?(?:```|~~~|\z)"#, "\n")
        replace(#"(?i)<br\s*/?>"#, "\n")
        replace(#"<((?:https?://|mailto:)[^>\s]+)>"#, "$1")
        replace(#"</?[A-Za-z][^>\n]{0,200}>|<!--.*?-->"#, "")
        replace(#"!?\[([^\]\n]*)\]\((?:[^()\s]|\([^()\s]*\))*(?:\s+"[^"\n]*")?\)"#, "$1")
        replace(#"\[([^\]\n]+)\]\[[^\]\n]*\]"#, "$1")
        replace(#"\s?\[\^?\d{1,3}\]"#, "")
        t = spoken(code: t, language: code)
        // An address says nothing to the ear. Its last mark may belong to the sentence.
        replace(#"(?i)\bmailto:"#, "")
        replace(#"(?i)\b(?:[a-z][a-z0-9+.-]*://|www\.)[^\s<>"”»]*[^\s<>"”».,;:!?…)\]*_]"#, links[code] ?? "")
        replace(#"(?<![\w/~.])(?:~|/[\w.@-]+)(?:/[^\s/,;:!?"”»]+)*/([^\s/,;:!?"”»]*[^\s/,;:!?"”».])/?"#, "$1")
        t = t.components(separatedBy: "\n").map(line).filter { !$0.isEmpty }.map { ended($0, code) }.joined(separator: " ")
        replace(#"\*\*|~~|(?<!\w)__(?=\S)|(?<=\S)__(?!\w)"#, "")
        replace(#"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#, "$1")
        replace(#"(?<![\w_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w_])"#, "$1")
        replace(#"\\([\\`{}\[\]()#+\-.!|>~])"#, "$1")
        for (mark, sign) in [
            ("\u{E000}", "*"), ("\u{E001}", "_"), ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&"),
        ] {
            t = t.replacingOccurrences(of: mark, with: sign)
        }
        for (key, name) in keys { t = t.replacingOccurrences(of: key, with: name + " ") }
        replace(#"\s*[→⇒›▸]\s*|(?<=\p{L}{2}) > (?=\p{L}{2})"#, ", ")
        t = withoutPictures(t)
        replace(#"\(\s*\)|\[\s*\]"#, "")
        replace(#"[ \t\x{A0}]{2,}"#, " ")
        replace(#"\s+([,.])(?=\s|$)"#, "$1")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.contains { $0.isLetter || $0.isNumber } ? t : ""
    }

    /// One line without its Markdown: "- **Paris**" → "**Paris**", "| a | b |" → "a, b".
    private static func line(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        func has(_ pattern: String) -> Bool { t.range(of: pattern, options: .regularExpression) != nil }
        if has(#"^(?:[-*_]\s*){3,}$"#) || has(#"^\|?[\s:|-]*-[\s:|-]*\|[\s:|-]*$"#) { return "" }
        if t.hasPrefix("|") {
            return t.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
        for pattern in [#"^(?:>\s?)+"#, #"^#{1,6}\s+"#, #"^(?:[-*+•◦▪‣–]|\d{1,3}[.)])\s+"#, #"^\[[ xX]\]\s+"#, #"^#{1,6}\s+"#, #"\s+#+$"#] {
            t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return t
    }

    /// Two lines said one after the other need a stop between them.
    private static func ended(_ line: String, _ language: String) -> String {
        guard let last = line.last(where: { !"*_`\"”’'»)]」』） ".contains($0) }), last.isLetter || last.isNumber || last.isSymbol || last == "%" else {
            return line
        }
        return line + (["ja": "。", "hi": "।"][language] ?? ".")
    }

    /// `cmd+v` or `Settings` is a name, and is said. The rest is code.
    private static func spoken(code text: String, language: String) -> String {
        let parts = text.components(separatedBy: "`")
        guard parts.count > 2 else { return parts.joined() }
        return parts.enumerated().map { i, part in
            guard i % 2 == 1, i < parts.count - 1 else { return part }
            let isName = part.count <= 40 && part.range(of: #"^[\p{L}\p{N}][\p{L}\p{N} .+'’&%-]*$"#, options: .regularExpression) != nil
            return isName ? part : snippets[language] ?? ""
        }.joined()
    }

    private static func withoutPictures(_ text: String) -> String {
        var out = String.UnicodeScalarView(), dropped = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x1F000...0x1FAFF, 0x2600...0x27BF, 0x2B00...0x2BFF, 0x20E3, 0xE0020...0xE007F, 0xFE0F, 0x2300...0x23FF, 0x25A0...0x25FF: dropped = true
            case 0x200D where dropped: break  // joins two pictures; in Hindi it joins letters
            default:
                out.append(scalar)
                dropped = false
            }
        }
        return String(out)
    }

    /// The signs of keys, as people call them.
    private static let keys = [
        ("⌘", "Command"), ("⌥", "Option"), ("⌃", "Control"), ("⇧", "Shift"), ("↩", "Return"), ("⏎", "Return"), ("⎋", "Escape"), ("⌫", "Delete"), ("⇥", "Tab"),
        ("↑", "Up"), ("↓", "Down"), ("←", "Left"),
    ]

    // MARK: Hover's own words

    /// "fr" for "fr-FR" and "fr_FR"; Norwegian is "no".
    static func code(_ language: String) -> String {
        let code = String(language.prefix { $0 != "-" && $0 != "_" }).lowercased()
        return code == "nb" || code == "nn" ? "no" : code
    }

    static func done(_ language: String) -> String { finished[code(language)] ?? "Done." }

    /// The answer has nothing that can be said: a block of code, a picture.
    static func onScreen(_ language: String) -> String? { ["en": "The answer is on the screen.", "fr": "La réponse est à l’écran."][code(language)] }

    private static let finished = [
        "en": "Done.", "fr": "C’est fait.", "de": "Erledigt.", "es": "Hecho.", "it": "Fatto.", "pt": "Feito.", "nl": "Klaar.", "pl": "Gotowe.", "sv": "Klart.",
        "no": "Ferdig.", "fi": "Valmis.", "ja": "できました。", "ko": "완료했어요.", "ar": "تم.", "hi": "हो गया।",
    ]
    private static let links = [
        "en": "a link", "fr": "un lien", "de": "ein Link", "es": "un enlace", "it": "un link", "pt": "um link", "nl": "een link", "pl": "link", "sv": "en länk",
        "no": "en lenke", "fi": "linkki", "ja": "リンク", "ko": "링크", "ar": "رابط", "hi": "लिंक",
    ]
    private static let snippets = [
        "en": "some code", "fr": "du code", "de": "Code", "es": "código", "it": "codice", "pt": "código", "nl": "code", "pl": "kod", "sv": "kod", "no": "kode",
        "fi": "koodi", "ja": "コード", "ko": "코드", "ar": "رمز", "hi": "कोड",
    ]

    /// A few words on a step, from its caption: "Click · Dark mode" → "Clicking Dark mode". What is typed is not repeated: it can be long or
    /// private. Nil: nothing worth hearing.
    static func step(_ caption: String, french: Bool) -> String? {
        let parts = caption.components(separatedBy: " · "), verb = parts[0].components(separatedBy: " (")[0]
        let what = words(parts.dropFirst().joined(separator: " · ").replacingOccurrences(of: #" \([a-z+]+\)$"#, with: "", options: .regularExpression))
            .split(separator: " ")
        let name = what.prefix(6).joined(separator: " ")
        switch verb {
        case "Click", "Double-click", "Right-click": return name.isEmpty ? nil : french ? "Clic sur \(name)" : "Clicking \(name)"
        case "Open": return name.isEmpty ? nil : french ? "J’ouvre \(name)" : "Opening \(name)"
        case "Go to": return french ? "J’ouvre une page" : "Opening a page"
        case "Type": return french ? "J’écris" : "Typing"
        case "Scroll", "Scroll down", "Scroll up", "Centering", "Scrolling to the end", "Scrolling to the top": return french ? "Je fais défiler" : "Scrolling"
        case "Looking for": return name.isEmpty ? nil : french ? "Je cherche \(name)" : "Looking for \(name)"
        case "Reading", "Reading the page", "Reading the spreadsheet", "Reading the folder": return french ? "Je lis" : "Reading"
        case "Edit", "Add", "Delete": return french ? "Je modifie le texte" : "Editing the text"
        case "Editing the spreadsheet": return french ? "Je modifie le tableau" : "Editing the spreadsheet"
        case "Working on the files": return french ? "Je m’occupe des fichiers" : "Working on the files"
        case "Copying", "Copying the table": return french ? "Je copie" : "Copying"
        case "Drawing", "Painting", "Drawing on Excalidraw": return french ? "Je dessine" : "Drawing"
        case "Watching": return french ? "J’attends un changement" : "Waiting for a change"
        default: return nil  // keys, waits and the pointer: the screen shows them
        }
    }
}

/// What is said of one answer, while it is written and once it is complete.
struct AnswerAloud {
    let talk: Talk
    /// Tells the language of a text ("fr-FR"): asked once, when there is a sentence to say.
    private let tongue: (String) -> String
    /// The language of its voice, once something is said.
    private(set) var language = ""
    private var feed = SentenceFeed()
    /// Finished sentences that were not said.
    private var kept: [String] = []
    private var began = false, saidSomething = false

    init(talk: Talk, language: @escaping (String) -> String) { (self.talk, tongue) = (talk, language) }

    /// The text so far → what can be said now. `normal` says the first sentence at once and keeps the second for the end: a question may come there.
    mutating func write(_ text: String) -> [String] {
        guard talk == .chatty || talk == .normal && !began else { return [] }
        let new = feed.feed(text)
        guard !new.isEmpty else { return [] }
        began = true
        if language.isEmpty { language = tongue(text) }
        if talk == .chatty { return say(new) }
        kept = Array(new.dropFirst())
        return say(Array(new.prefix(1)))
    }

    /// The complete text → what is still to be said. `asks`: it waits for the user's answer. `order`: about an order, and then all of it is said.
    /// When it is not the text that was written, no sentence is said twice.
    mutating func end(_ text: String, asks: Bool, order: Bool = false) -> [String] {
        let left = Set((kept + feed.finish(text)).map(SentenceFeed.key)), units = SpokenText.units(SentenceFeed.cut(text))
        if language.isEmpty { language = tongue(text) }
        func open(_ unit: [String]) -> [String] { unit.filter { left.contains(SentenceFeed.key($0)) } }
        let lines: [String]
        if talk == .chatty || order {
            lines = say(units.flatMap(open))
        } else {
            let question = asks ? units.lastIndex { $0.contains(where: SpokenText.asks) } ?? units.indices.last : nil
            var chosen = talk == .quiet ? [] : Array(units.indices.prefix(2))
            if let question, !chosen.contains(question) { chosen = Array(chosen.prefix(1)) + [question] }
            lines = say(chosen.flatMap { SpokenText.short(open(units[$0])) })
            if chosen.isEmpty { return [] }
        }
        guard lines.isEmpty, !saidSomething, !units.isEmpty, let onScreen = SpokenText.onScreen(language) else { return lines }
        return [onScreen]
    }

    private mutating func say(_ sentences: [String]) -> [String] {
        let lines = SpokenText.said(sentences, language)
        if !lines.isEmpty { saidSomething = true }
        return lines
    }
}
