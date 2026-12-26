import Foundation

/// The voices as `say` knows them, and what it is given.
enum SayVoice {
    struct Listed: Equatable, Sendable {
        let name: String
        /// As `say` writes it: "en_US", "ar_001", "es_419".
        let language: String
    }

    /// The answer to `say -v ?`: one voice a line, its name, its language, and after a "#" a sample.
    static func list(_ output: String) -> [Listed] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            // Names have spaces and parentheses of their own: the language is the last word before the sample.
            guard let found = line.prefix(while: { $0 != "#" }).wholeMatch(of: #/\s*(.+?)\s+([a-z]{2,3}_(?:[A-Z]{2}|[0-9]{3}))\s*/#) else { return nil }
            return Listed(name: String(found.1), language: String(found.2))
        }
    }

    /// Voices made for fun, which `say` lists among the others.
    private static let jokes: Set<String> = [
        "Albert", "Bad News", "Bahh", "Bells", "Boing", "Bubbles", "Cellos", "Good News", "Jester", "Organ", "Superstar", "Trinoids", "Whisper", "Wobble",
        "Zarvox",
    ]

    /// Whether a listed name is this voice: with the quality in it (3), the name as it is (2), only without what is in parentheses (1), or not (0).
    private static func fit(_ other: String, name: String, detail: String) -> Int {
        func bare(_ name: String) -> String { name.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces) }
        if !detail.isEmpty, other == "\(name) (\(detail))" { return 3 }
        if other == name { return 2 }
        return bare(other) == bare(name) ? 1 : 0
    }

    /// Whether this very voice is listed, in its quality.
    static func lists(name: String, detail: String, language: String, in listed: [Listed]) -> Bool {
        listed.contains { SpokenText.code($0.language) == SpokenText.code(language) && fit($0.name, name: name, detail: detail) >= (detail.isEmpty ? 1 : 3) }
    }

    /// The listed voice that stands for Apple's voice of this `name`, quality (`detail`) and language. When it is not there, another of the
    /// language, the same region first. Nil: the language has none.
    static func pick(name: String, detail: String, language: String, from listed: [Listed]) -> String? {
        func rank(_ voice: Listed) -> [Int] {
            let fits = fit(voice.name, name: name, detail: detail)
            return [fits > 0 ? 1 : 0, jokes.contains(voice.name) ? 0 : 1, VoiceChoice.normal(voice.language) == VoiceChoice.normal(language) ? 1 : 0, fits]
        }
        // Of equals, the first listed.
        return listed.filter { SpokenText.code($0.language) == SpokenText.code(language) }.max { rank($0).lexicographicallyPrecedes(rank($1)) }?.name
    }

    /// `speed`: 1 is normal, which `say` needs not be told. The words come on its standard input, never here.
    static func arguments(voice: String?, speed: Double, file: String) -> [String] {
        let name = voice.map { ["-v", $0] } ?? []
        let rate = speed == 1 ? [] : ["-r", String(Int((180 * speed).rounded()))]
        return name + rate + ["-o", file, "--file-format=WAVE", "--data-format=LEI16@24000", "-f", "-"]
    }

    /// The sentence as `say` gets it. "[[" starts a command to its older voices: it is broken up, so that nothing is taken for one.
    static func text(_ sentence: String) -> String {
        var text = String.UnicodeScalarView()
        for scalar in sentence.unicodeScalars where scalar != "\0" {
            if scalar == "[", text.last == "[" { text.append(" ") }
            text.append(scalar)
        }
        return String(text)
    }
}
