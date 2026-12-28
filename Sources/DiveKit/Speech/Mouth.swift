import Foundation

/// Where Hover's voice comes out: 24 kHz mono PCM16, one piece right after the other.
protocol SpeechOutput: AnyObject, Sendable {
    /// `heard` comes once, on any thread: the piece was played, or dropped. False: this output cannot play.
    func play(_ sound: Data, heard: @escaping @Sendable (Bool) -> Void)
    /// Drops what plays and what waits, now.
    func flush()
}

/// Says sentences: it has them turned into sound, plays them one after the other, and tells when Hover speaks. `SpeechLine` decides. When the
/// chosen voice gives no sound, the other one says the same sentence. The task never waits for any of it.
@MainActor final class Mouth {
    /// The voices and the user's choices. A self-test has its own.
    struct Voices {
        var chosen: @MainActor () -> SpeechVoice.Engine
        var engine: @Sendable (SpeechVoice.Engine) -> SpeechEngine
        var voice: @MainActor (SpeechVoice.Engine, String) -> String?
        var speed: @MainActor () -> Double
    }

    /// Hover's voice begins (true), or is over. While it lasts and the user cannot talk over it, the microphone hears nothing.
    var onSpeaking: ((Bool) -> Void)?
    /// The rest of the answer would come too late to be worth hearing: no voice was ready.
    var onTooLate: (() -> Void)?
    var onLog: ((String, [String: Any]) -> Void)?
    /// The player beside the open microphone: what plays there can be taken out of what the microphone hears.
    weak var besideMicrophone: SpeechOutput?
    /// Knows Hover's own words when the microphone hears them.
    private(set) var echo: EchoGuard
    /// What was said since the voice began. Still there when `onSpeaking(false)` comes.
    private(set) var said: Set<SpokenText.Kind> = []

    private let voices: Voices
    private let loudspeaker: SpeechOutput
    /// What is loaded, and how long a voice may take.
    private var readiness: VoiceReadiness
    private var output: SpeechOutput?
    private var line = SpeechLine()
    private var takes: [Int: Take] = [:]
    private var watch: Task<Void, Never>?
    /// When what is in the player will have been heard.
    private var due: TimeInterval = 0
    private var lips = SpeechLips()
    private var changedAt: TimeInterval = 0
    private var endedAt = -TimeInterval.infinity
    private var heldAt: TimeInterval?
    /// Times in a row that a voice made no sound, and when: after two, the other one is asked first for a while, or every reply would begin late.
    private var failures: [SpeechVoice.Engine: (count: Int, at: TimeInterval)] = [:]
    /// So for the reply under way.
    private var swapped = false
    /// Neither voice made a sound: nothing is tried until then.
    private var restsUntil: TimeInterval = 0

    /// One try at a sentence.
    private struct Take {
        let line: SpeechLine.Line
        let engine: SpeechVoice.Engine
        let work: Task<Void, Never>
        /// No other voice is left to try.
        let isLast: Bool
        /// When it was asked for, or its last piece came.
        var newsAt: TimeInterval
        var waiting: [Data] = []
        var playing = false, complete = false
        /// Pieces in the player, and when the last one is over.
        var inPlayer = 0
        var due: TimeInterval = 0
    }

    /// `applePatience` nil: half as long again as `patience`.
    init(
        voices: Voices, loudspeaker: SpeechOutput, echo: EchoGuard, patience: TimeInterval = 4, coldPatience: TimeInterval = 20,
        applePatience: TimeInterval? = nil
    ) {
        (self.voices, self.loudspeaker, self.echo) = (voices, loudspeaker, echo)
        readiness = VoiceReadiness(chosen: voices.chosen())
        (readiness.patience, readiness.coldPatience, readiness.applePatience) = (patience, coldPatience, applePatience ?? patience * 1.5)
    }

    /// Hover can be heard, or was a moment ago and goes on.
    var speaking: Bool { line.speaking }
    /// How far a mouth is open for what is heard now, 0…1. Nil: Hover says nothing.
    var open: Float? { line.speaking ? lips.open(at: Self.now()) : nil }
    /// `speaking`, or a voice is preparing its first sentence.
    var busy: Bool { line.busy }
    func saying(_ kind: SpokenText.Kind) -> Bool { line.lines.contains { $0.kind == kind } }
    /// Since when nothing is said: words that began before were not an answer to what was being said. Never, while something is.
    var quietSince: TimeInterval { line.busy ? .infinity : endedAt }

    /// Loads the voice model on this Mac ahead of the first sentence, if Hover will need it: it was chosen, or Apple's voice failed.
    func prepare(language: String) {
        voiceChanged()
        guard readiness.wantsLocal else { return }
        let from = voices.engine, voice = voices.voice(.local, language)
        Task.detached(priority: .utility) { [weak self] in
            if await from(.local).prepare(language: language, voice: voice) { await self?.isReady(language) }
        }
    }

    private func isReady(_ language: String) { readiness.worked(.local, language: language, at: Self.now()) }

    /// The user may have chosen another voice: back with Apple's, the model on this Mac is let go.
    func voiceChanged() {
        guard readiness.choose(voices.chosen()) else { return }
        failures = [:]
        let from = voices.engine
        Task.detached(priority: .utility) { from(.local).stop() }
    }

    /// `language`: BCP 47 ("fr-FR"). `waits`: the user must answer it.
    func say(_ sentences: [String], language: String, as kind: SpokenText.Kind, waits: Bool = false) {
        voiceChanged()
        let now = Self.now()
        guard now >= restsUntil else { return }
        if !line.busy { swapped = failures[voices.chosen()].map { $0.count >= 2 && now - $0.at < 300 } ?? false }
        carryOut(line.add(sentences, language: language, kind: kind, waits: waits || kind == .question, at: now))
    }

    /// The answer goes on (true): the microphone stays closed until the rest is said.
    func expects(more: Bool) { carryOut(line.expects(more: more)) }

    /// Silence, now: a new request, a stop, Esc.
    func stop() { carryOut(line.stop()) }

    /// The user is talking: Hover does not begin to speak over them.
    func hold(_ on: Bool) {
        heldAt = on ? Self.now() : nil
        carryOut(line.hold(on))
    }

    func dropSteps() { carryOut(line.dropSteps()) }

    /// The next request begins: how the last one ended is still told.
    func handOver() { carryOut(line.handOver()) }

    // MARK: the orders of the line

    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func carryOut(_ orders: [SpeechLine.Order]) {
        guard !orders.isEmpty else { return }
        changedAt = Self.now()
        for order in orders {
            switch order {
            case .render(let sentence, let other): render(sentence, other)
            case .play(let id):
                guard var take = takes[id] else { continue }
                echo.says(take.line.text, at: Self.now())
                said.insert(take.line.kind)
                let waiting = take.waiting
                take.waiting = []
                take.playing = true
                takes[id] = take
                for piece in waiting { send(piece, id) }
            case .forget(let id): takes.removeValue(forKey: id)?.work.cancel()
            case .silence:
                due = 0
                lips.clear()
                output?.flush()
            case .speaking(true):
                output = besideMicrophone ?? loudspeaker
                said = []
                onSpeaking?(true)
            case .speaking(false):
                endedAt = Self.now()
                echo.silent(at: endedAt)
                output = nil
                onSpeaking?(false)
            case .gaveUp(let sentence):
                restsUntil = Self.now() + 30
                onLog?("speechFailed", ["text": sentence.text])
            }
        }
        if line.busy, watch == nil { startWatch() }
    }

    private func render(_ sentence: SpeechLine.Line, _ other: Bool) {
        let id = sentence.id, chosen = voices.chosen()
        let engine = other != swapped ? SpeechVoice.Engine.allCases.first { $0 != chosen } ?? chosen : chosen
        let voice = voices.voice(engine, sentence.language), speed = voices.speed(), from = voices.engine
        // Nothing is heard yet: the sooner the first words come, the better. A later sentence is made while the one before it plays.
        let begins = !line.speaking
        // Not on the main thread: a voice can take its time to load.
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            let from = from(engine)
            let parts = begins ? from.parts(of: sentence.text, language: sentence.language, voice: voice) : [sentence.text]
            do {
                for (i, part) in parts.enumerated() {
                    var sound = SpeechSound()
                    for try await piece in from.sound(part, language: sentence.language, voice: voice, speed: speed) {
                        let ready = sound.add(piece)
                        if !ready.isEmpty { await self?.came(ready, id) }
                    }
                    guard !Task.isCancelled else { return }
                    let rest = sound.end()
                    guard sound.audible else { throw SpeechFailure.silent }
                    await self?.came(rest, id, last: i == parts.count - 1)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self?.failed(id, "\(error)")
            }
        }
        takes[id] = Take(line: sentence, engine: engine, work: work, isLast: other || swapped, newsAt: Self.now())
    }

    private func came(_ piece: Data, _ id: Int, last: Bool = false) {
        guard let take = takes[id] else { return }
        takes[id]?.newsAt = Self.now()
        takes[id]?.complete = last
        readiness.worked(take.engine, language: take.line.language, at: Self.now())
        if last { failures[take.engine] = nil }
        if !take.complete, take.waiting.isEmpty, take.inPlayer == 0 {
            // How long after the event Hover could be heard, and in which voice.
            onLog?("speechReady", ["engine": take.engine.rawValue, "ms": Int((Self.now() - take.line.since) * 1000), "length": take.line.text.count])
        }
        if take.playing { send(piece, id) } else { takes[id]?.waiting.append(piece) }
        carryOut(last ? line.complete(id) : line.sounds(id))
    }

    /// `loading`: the model was still on its way. That is not held against the voice.
    private func failed(_ id: Int, _ why: String, loading: Bool = false) {
        guard let take = takes[id] else { return }
        if !loading {
            failures[take.engine] = ((failures[take.engine]?.count ?? 0) + 1, Self.now())
            readiness.failed(take.engine)
        }
        onLog?("speechFellBack", ["engine": take.engine.rawValue, "error": why, "length": take.line.text.count, "loading": loading])
        carryOut(line.failed(id))
    }

    private func send(_ piece: Data, _ id: Int) {
        let start = max(due, Self.now())
        due = start + SpeechSound.seconds(piece)
        lips.play(piece, at: start)
        takes[id]?.due = due
        takes[id]?.inPlayer += 1
        output?.play(piece) { [weak self] ok in
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.heard(id, ok) } }
        }
    }

    private func heard(_ id: Int, _ ok: Bool) {
        guard let take = takes[id] else { return }
        guard ok else {
            onLog?("speechOutputFailed", [:])
            return stop()
        }
        lips.heard(at: Self.now())
        takes[id]?.inPlayer = take.inPlayer - 1
        if take.complete, take.inPlayer <= 1 { over(id) }
    }

    private func over(_ id: Int) {
        takes[id] = nil
        carryOut(line.played(id))
    }

    // MARK: what does not come

    /// Looks after voices that give nothing and players that say nothing: the microphone must not stay closed for them.
    private func startWatch() {
        watch = Task { [weak self, patience = readiness.patience] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(min(0.25, patience / 4) * 1e9))
                guard let self else { return }
                self.look(at: Self.now())
                if !self.line.busy { break }
            }
            self?.watch = nil
        }
    }

    private func look(at now: TimeInterval) {
        for (id, take) in takes.sorted(by: { $0.key < $1.key }) where takes[id] != nil {
            if !take.complete, take.inPlayer == 0 {
                let cold = readiness.isCold(take.engine, language: take.line.language, at: now)
                let limit = readiness.limit(
                    take.engine, language: take.line.language, last: take.isLast, midway: line.speaking, at: now, text: take.line.text)
                let isLate = !line.speaking && !VoiceReadiness.isWorthSaying(take.line, at: now)
                if isLate || now - take.newsAt > limit && take.isLast && cold {
                    // The model goes on loading for the next time.
                    onLog?("speechTooLate", ["engine": take.engine.rawValue])
                    let isCurrent = line.isCurrent(id)
                    carryOut(line.tooLate(id))
                    if isCurrent { onTooLate?() }
                } else if now - take.newsAt > limit {
                    failed(id, "no sound after \(limit) s", loading: cold)
                }
            } else if take.playing, now > take.due + 3, take.complete || now - take.newsAt > 3 {
                // The player stopped telling what was heard, perhaps in the middle of a sentence that never ended either.
                onLog?("speechLost", ["engine": take.engine.rawValue])
                take.work.cancel()
                carryOut(line.complete(id))  // no more of it will come
                over(id)
            }
        }
        // Nobody talks that long without a break.
        if let heldAt, now - heldAt > 30 { hold(false) }
        // The rest of an answer that never came.
        if takes.isEmpty, line.speaking, now - changedAt > 10 { expects(more: false) }
    }
}
