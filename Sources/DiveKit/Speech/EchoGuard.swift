import Foundation

/// Tells Hover's own voice from the user's in what the microphone heard: by the time (once Hover is silent, a voice that goes on is the user's)
/// and by the words. An echo is never a request, and never an answer.
struct EchoGuard {
    /// Words that count whoever said them: "stop" and "no" do no harm.
    let always: (String) -> Bool
    /// Words that may agree to something.
    let agrees: (String) -> Bool

    /// What Hover said without a break.
    private struct Speech {
        var words: [String] = []
        let from: TimeInterval
        var until: TimeInterval?
    }
    private var speeches: [Speech] = []

    /// How long the last words can still sound in the room, or be on their way to a wireless speaker (s).
    static let tail: TimeInterval = 0.5
    /// How long what Hover said is remembered (s).
    static let memory: TimeInterval = 4
    /// A sound this short under Hover's voice says nothing sure (s): it silences Hover, and is no request.
    static let blip: TimeInterval = 0.6

    init(always: @escaping (String) -> Bool, agrees: @escaping (String) -> Bool) { (self.always, self.agrees) = (always, agrees) }

    /// Hover begins to say this, or goes on with it.
    mutating func says(_ text: String, at time: TimeInterval) {
        if speeches.last.map({ $0.until != nil }) ?? true {
            speeches.removeAll { $0.until.map { time - $0 > 60 } ?? false }
            speeches.append(Speech(from: time))
        }
        speeches[speeches.count - 1].words += Self.words(text)
    }

    /// Hover is silent: it said all, or was stopped.
    mutating func silent(at time: TimeInterval) {
        if let last = speeches.indices.last, speeches[last].until == nil { speeches[last].until = time }
    }

    enum Voice {
        case user, hover
        /// Too short under Hover's voice to tell.
        case unclear
    }

    /// Whose words were heard from `from` to `until`. In doubt, not the user's.
    func voice(_ heard: String, from: TimeInterval, until: TimeInterval) -> Voice {
        let words = Self.words(heard)
        guard !words.isEmpty, !always(heard) else { return .user }
        var voice = Voice.user
        for speech in speeches {
            let end = speech.until ?? .infinity
            guard until > speech.from, from < end + Self.memory else { continue }
            let likeness = Self.likeness(of: words, to: speech.words)
            if agrees(heard), likeness == 1 { return .hover }
            if until <= end + Self.tail {
                if likeness >= 0.5 { return .hover }
                if from < end, until - from < Self.blip { voice = .unclear }
            } else if words.count >= 7, likeness >= 0.85 {
                return .hover  // a speaker that is seconds late says whole sentences again; a user's answer repeats a few words of the question
            }
        }
        return voice
    }

    /// Letters and digits, folded. Chinese and Japanese characters count one by one: there are no spaces between their words.
    static func words(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var words: [String] = [], word = ""
        for c in folded {
            let dense = c.unicodeScalars.first.map { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) } ?? false
            if dense || !(c.isLetter || c.isNumber) {
                if !word.isEmpty { words.append(word) }
                word = ""
                if dense { words.append(String(c)) }
            } else {
                word.append(c)
            }
        }
        return word.isEmpty ? words : words + [word]
    }

    /// The share of `heard` that is in `said`, in the same order and close together.
    static func likeness(of heard: [String], to said: [String]) -> Double {
        guard !heard.isEmpty, !said.isEmpty else { return 0 }
        let window = heard.count * 2 + 2
        var best = 0
        for start in 0...max(0, said.count - window) {
            var row = [Int](repeating: 0, count: heard.count + 1)
            for word in said[start..<min(said.count, start + window)] {
                var corner = 0
                for (i, other) in heard.enumerated() {
                    let above = row[i + 1]
                    row[i + 1] = alike(word, other) ? corner + 1 : max(above, row[i])
                    corner = above
                }
            }
            best = max(best, row[heard.count])
        }
        return Double(best) / Double(heard.count)
    }

    /// The same word, give or take what speech recognition gets wrong: one letter of a word of four, two of a long one.
    private static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b), slack = min(x.count, y.count) < 4 ? 0 : min(x.count, y.count) < 7 ? 1 : 2
        guard slack > 0, abs(x.count - y.count) <= slack else { return false }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var corner = row[0]
            row[0] = i
            for j in 1...y.count {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, corner + (x[i - 1] == y[j - 1] ? 0 : 1))
                corner = above
            }
        }
        return row[y.count] <= slack
    }
}
