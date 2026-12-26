import Foundation

/// Which of the installed voices reads a language when the user chose none: the best quality first, then their region.
struct VoiceChoice: Equatable {
    let id: String
    /// BCP 47 ("en-GB").
    let language: String
    /// 1: comes with the Mac. 2: enhanced. 3: premium.
    let quality: Int
    /// The voice macOS itself takes for its language.
    var usual = false

    /// Made long ago, they sound like machines: only when a language has nothing else.
    private var isOld: Bool { id.hasPrefix("com.apple.eloquence.") || id.hasPrefix("com.apple.speech.synthesis.voice.") }

    static func best(of voices: [VoiceChoice], for language: String) -> String? {
        let wanted = normal(language), family = SpokenText.code(language)
        func rank(_ v: VoiceChoice) -> [Int] { [v.isOld ? 0 : 1, v.quality, normal(v.language) == wanted ? 1 : 0, v.usual ? 1 : 0] }
        return voices.filter { SpokenText.code($0.language) == family }.max { a, b in
            let (x, y) = (rank(a), rank(b))
            return x == y ? a.id > b.id : x.lexicographicallyPrecedes(y)
        }?.id
    }

    private static func normal(_ language: String) -> String { language.replacingOccurrences(of: "_", with: "-").lowercased() }
}
