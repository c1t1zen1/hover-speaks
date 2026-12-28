import Foundation

/// The sentences waiting to be said, and who has the microphone. It decides and does nothing: the `Mouth` carries out its orders and tells it
/// what happened. Every try at a sentence has a number of its own, so a late call from one that was stopped changes nothing.
struct SpeechLine {
    struct Line: Equatable, Sendable {
        let id: Int
        let text: String
        let language: String
        let kind: SpokenText.Kind
        /// It ends in a question that the user must answer.
        var waits = false
        /// When Hover had it to say.
        var since: TimeInterval = 0
    }

    enum Order: Equatable {
        /// Ask a voice for the sound of this sentence: the one the user chose, or the `other`.
        case render(Line, other: Bool)
        /// Its sound may be played: what has come, and what comes.
        case play(Int)
        /// Its sound is not wanted any more.
        case forget(Int)
        /// Drop all that is in the player.
        case silence
        /// Hover's voice begins (true) or is over: nobody listens in between, unless the user can talk over it.
        case speaking(Bool)
        /// Neither voice made a sound. The screen has the text.
        case gaveUp(Line)
    }

    private struct Entry {
        var line: Line
        /// The other voice was asked for it.
        var other: Bool
        var asked = false, sounds = false, complete = false, playing = false
        /// The request it is about: one that is over keeps no hold on what is said of the next.
        var request = 0
    }

    private var entries: [Entry] = []
    private var last = 0, request = 0
    /// The chosen voice made no sound: the other one keeps the word until Hover is silent, or the reply would change voices.
    private var other = false
    private(set) var speaking = false
    /// The user is talking: nothing new is said meanwhile.
    private var held = false
    /// More of the answer is being written: the microphone stays closed after its first sentence.
    private var expectsMore = false

    /// Something is said, or will be.
    var busy: Bool { !entries.isEmpty || speaking }
    /// The sentences being said or waiting.
    var lines: [Line] { entries.map(\.line) }

    /// Adds sentences at the end. Words on a step are news: they take the place of older ones that still wait, and never wait behind an answer.
    mutating func add(_ texts: [String], language: String, kind: SpokenText.Kind, waits: Bool = false, at now: TimeInterval = 0) -> [Order] {
        guard !texts.isEmpty else { return [] }
        if kind == .step, entries.contains(where: { $0.line.kind != .step }) || held { return [] }
        var orders: [Order] = []
        // Steps make room: for the next one, and for what the user waits for.
        for entry in entries where entry.line.kind == .step && !entry.playing && entry.asked { orders.append(.forget(entry.line.id)) }
        entries.removeAll { $0.line.kind == .step && !$0.playing }
        for text in texts {
            last += 1
            entries.append(Entry(line: Line(id: last, text: text, language: language, kind: kind, waits: waits, since: now), other: other, request: request))
        }
        return orders + advance()
    }

    /// More sentences will come, or no more.
    mutating func expects(more: Bool) -> [Order] {
        expectsMore = more && busy
        return advance()
    }

    /// The first sound of a sentence has come.
    mutating func sounds(_ id: Int) -> [Order] { change(id) { $0.sounds = true } }

    /// All its sound has come.
    mutating func complete(_ id: Int) -> [Order] { change(id) { ($0.sounds, $0.complete) = (true, true) } }

    /// All its sound was heard.
    mutating func played(_ id: Int) -> [Order] {
        guard let i = entries.firstIndex(where: { $0.line.id == id && $0.playing && $0.complete }) else { return [] }
        entries.removeSubrange(...i)  // those before it were heard too
        return advance()
    }

    /// No sound, or it broke off: the other voice says the same sentence, once.
    mutating func failed(_ id: Int) -> [Order] {
        guard let i = entries.firstIndex(where: { $0.line.id == id && !$0.complete }) else { return [] }
        let entry = entries[i]
        guard !entry.other else { return [.gaveUp(entry.line)] + stop() }
        other = true
        var orders: [Order] = []
        // It was being heard: only its own sound is in the player, for the next one waits until this one is complete.
        if entry.playing { orders.append(.silence) }
        for j in i..<entries.count {
            if entries[j].asked { orders.append(.forget(entries[j].line.id)) }
            let old = entries[j].line
            last += 1
            entries[j] = Entry(
                line: Line(id: last, text: old.text, language: old.language, kind: old.kind, waits: old.waits, since: old.since), other: true,
                request: entries[j].request)
        }
        return orders + advance()
    }

    /// The sound of this sentence would come too late. The questions behind it are still asked, the rest of the line is not said.
    mutating func tooLate(_ id: Int) -> [Order] {
        guard let entry = entries.first(where: { $0.line.id == id && !$0.playing }) else { return [] }
        guard !entry.line.waits else { return stop() }
        func isLate(_ other: Entry) -> Bool { !other.playing && !other.line.waits && other.request == entry.request }
        let late = entries.filter(isLate)
        entries.removeAll(where: isLate)
        return late.filter(\.asked).map { .forget($0.line.id) } + advance()
    }

    /// This sentence is about the request under way, not about the one before it.
    func isCurrent(_ id: Int) -> Bool { entries.contains { $0.line.id == id && $0.request == request } }

    /// Silence, now.
    mutating func stop() -> [Order] {
        expectsMore = false
        guard busy else { return [] }
        let asked = entries.filter(\.asked).map { Order.forget($0.line.id) }
        entries = []
        return asked + (speaking ? [.silence] : []) + advance()
    }

    /// The task goes on without these words: what is said of its steps is over, answers and questions are not.
    mutating func dropSteps() -> [Order] {
        let waiting = entries.filter { $0.line.kind == .step && !$0.playing }
        entries.removeAll { $0.line.kind == .step && !$0.playing }
        return waiting.filter(\.asked).map { .forget($0.line.id) } + advance()
    }

    /// The next request begins, and the user did not say it over Hover's voice: how the last one ended is still told. Its steps are old news,
    /// and its questions are not asked any more.
    mutating func handOver() -> [Order] {
        expectsMore = false
        request += 1
        func isOver(_ line: Line) -> Bool { line.waits || line.kind == .question }
        guard !entries.contains(where: { $0.playing && isOver($0.line) }) else { return stop() }
        let over = entries.filter { !$0.playing && (isOver($0.line) || $0.line.kind == .step) }
        entries.removeAll { !$0.playing && (isOver($0.line) || $0.line.kind == .step) }
        return over.filter(\.asked).map { .forget($0.line.id) } + advance()
    }

    /// The user began to talk (true), or is done: Hover does not start to speak over them. A sentence under way goes on.
    mutating func hold(_ on: Bool) -> [Order] {
        held = on
        return advance()
    }

    private mutating func change(_ id: Int, _ change: (inout Entry) -> Void) -> [Order] {
        guard let i = entries.firstIndex(where: { $0.line.id == id }) else { return [] }
        change(&entries[i])
        return advance()
    }

    /// The first sentence is asked for, and the one after it as soon as the voice is done with the first, which still plays. The first is played as
    /// its sound comes; the next one follows in the player once it is complete too, so that there is no gap, or takes the first place.
    private mutating func advance() -> [Order] {
        var orders: [Order] = []
        for i in entries.indices.prefix(2) where !entries[i].asked && (i == 0 || entries[0].complete) {
            entries[i].asked = true
            orders.append(.render(entries[i].line, other: entries[i].other))
        }
        for i in entries.indices.prefix(2) where entries[i].sounds && !entries[i].playing {
            guard i == 0 ? speaking || !held : entries[0].playing && entries[0].complete && entries[i].complete else { break }
            if !speaking {
                speaking = true
                orders.append(.speaking(true))
            }
            entries[i].playing = true
            orders.append(.play(entries[i].line.id))
        }
        if entries.isEmpty {
            if !expectsMore, speaking {
                speaking = false
                orders.append(.speaking(false))
            }
            if !speaking { other = false }
        }
        return orders
    }
}
