import Foundation

/// What the Voice page and the menus show of the installed voices: which ones, in what order, with which words.
public enum VoiceList {
    /// The voices of one engine, under its heading.
    public struct Group: Equatable, Sendable {
        public let engine: SpeechVoice.Engine
        public let voices: [SpeechVoice]
    }

    /// The most voices a menu holds.
    public static let menuLimit = 8

    /// The language whose voices are offered: the one chosen for spoken input, else the Mac's first one.
    public static func language(spoken: String?, preferred: [String]) -> String {
        let first = spoken ?? preferred.first ?? "en"
        let code = family(first)
        return code.isEmpty ? "en" : code
    }

    /// "en" for "en-US" and "en_GB".
    static func family(_ language: String) -> String {
        String(language.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }

    /// The voices of `language`, one group for each engine that has some, the best voice first. `region`: the accent
    /// preferred among equals ("en-US").
    public static func groups(_ voices: [SpeechVoice], language: String, region: String) -> [Group] {
        SpeechVoice.Engine.allCases.compactMap { engine in
            var seen: Set<String> = []
            let own = sorted(voices.filter { $0.engine == engine && family($0.language) == family(language) }, region: region)
                .filter { seen.insert($0.id).inserted }  // a voice with several accents shows once
            return own.isEmpty ? nil : Group(engine: engine, voices: own)
        }
    }

    private static func sorted(_ voices: [SpeechVoice], region: String) -> [SpeechVoice] {
        func key(_ v: SpeechVoice) -> (Int, Int, String, String, String, String) {
            let accent = v.language.replacingOccurrences(of: "_", with: "-").lowercased() == region.lowercased() ? 0 : 1
            // Local voices are listed model by model.
            let model = v.engine == .local ? v.detail.lowercased() : ""
            return (quality(v), accent, model, v.name.lowercased(), v.id, v.language)
        }
        return voices.sorted { key($0) < key($1) }
    }

    /// Premium, then Enhanced, then the plain ones. Apple's old novelty and Eloquence voices come last.
    private static func quality(_ v: SpeechVoice) -> Int {
        guard v.engine == .apple else { return 0 }
        switch v.detail {
        case "Premium": return 0
        case "Enhanced": return 1
        default:
            return v.id.hasPrefix("com.apple.eloquence.") || v.id.hasPrefix("com.apple.speech.synthesis.voice.") ? 3 : 2
        }
    }

    /// The voice the user chose, if it is still installed. Nil: Hover takes the best one.
    public static func chosen(_ groups: [Group], engine: SpeechVoice.Engine, id: String?) -> SpeechVoice? {
        groups.first { $0.engine == engine }?.voices.first { $0.id == id }
    }

    /// At most `limit` voices for a menu: the best of Apple's, room for a few local ones, and always the chosen one.
    public static func menu(_ groups: [Group], chosen: SpeechVoice?, limit: Int = menuLimit) -> [SpeechVoice] {
        let apple = groups.first { $0.engine == .apple }?.voices ?? []
        let local = groups.first { $0.engine == .local }?.voices ?? []
        let kept = min(local.count, max(3, limit - apple.count))
        var first = Array(apple.prefix(max(0, limit - kept)))
        var second = Array(local.prefix(limit - first.count))
        if let chosen, !(first + second).contains(chosen) {
            if chosen.engine == .apple, !first.isEmpty {
                first[first.count - 1] = chosen
            } else if !second.isEmpty {
                second[second.count - 1] = chosen
            }
        }
        return first + second
    }

    /// No Premium or Enhanced voice of Apple for the language: the user can download a better one.
    public static func onlyBasicApple(_ groups: [Group]) -> Bool {
        !(groups.first { $0.engine == .apple }?.voices ?? []).contains { $0.detail == "Premium" || $0.detail == "Enhanced" }
    }

    /// Where macOS downloads better voices. The pane changed its name in macOS 26.
    public static func downloadHint(macOS major: Int) -> String {
        let path =
            major >= 26
            ? "Read & Speak → System voice → Info button"
            : "Spoken Content → System voice → Manage Voices"
        return "Better Apple voices are free: System Settings → Accessibility → \(path)."
    }

    public static func title(_ engine: SpeechVoice.Engine) -> String {
        engine == .apple ? "Apple" : "On this Mac"
    }

    /// A voice on one line: "Ava (Premium)".
    public static func menuTitle(_ voice: SpeechVoice) -> String {
        voice.detail.isEmpty ? voice.name : "\(voice.name) (\(voice.detail))"
    }

    public static func title(_ talk: Talk) -> String {
        switch talk {
        case .quiet: return "Quiet"
        case .normal: return "Normal"
        case .chatty: return "Chatty"
        }
    }

    public static func line(_ talk: Talk) -> String {
        switch talk {
        case .quiet: return "Only questions and errors."
        case .normal: return "Also short answers, and “Done”."
        case .chatty: return "Also whole answers, and a few words on each step."
        }
    }

    /// "1×", "1.3×".
    public static func speed(_ value: Double) -> String {
        String(format: "%g×", (value * 100).rounded() / 100)
    }
}
