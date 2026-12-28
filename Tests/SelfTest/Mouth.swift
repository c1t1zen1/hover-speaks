import Foundation
@testable import DiveKit

/// A voice that makes the sound a test tells it to, without a Mac's voices.
final class TestVoice: SpeechEngine, @unchecked Sendable {
    enum Answer { case sound(Double), silence, error, nothing, breaksOff, hangs, slow(Double) }
    private let lock = NSLock()
    private var script: [String: Answer] = [:]
    private var asked: [String] = []
    private var cancelled: [String] = []
    private var made: [String] = [], stops = 0
    /// It gives no sound before all of what it was asked is made, as the models on this Mac.
    var inParts = false

    func parts(of sentence: String, language: String, voice: String?) -> [String] { inParts ? SentenceFeed.opening(sentence) : [sentence] }

    func answer(_ sentence: String, _ answer: Answer) { lock.withLock { script[sentence] = answer } }
    var sentences: [String] { lock.withLock { asked } }
    var stopped: [String] { lock.withLock { cancelled } }

    /// The languages it was made ready for, and the times it was let go.
    var prepared: [String] { lock.withLock { made } }
    var released: Int { lock.withLock { stops } }

    func voices() async -> [SpeechVoice] { [] }
    func prepare(language: String, voice: String?) async -> Bool {
        lock.withLock { made.append(language) }
        return true
    }
    func stop() { lock.withLock { stops += 1 } }
    func sound(_ sentence: String, language: String, voice: String?, speed: Double) -> AsyncThrowingStream<Data, Error> {
        let answer = lock.withLock { () -> Answer in
            asked.append(sentence)
            return script[sentence] ?? .sound(0.05)
        }
        return AsyncThrowingStream { stream in
            stream.onTermination = { [weak self] end in
                if case .cancelled = end { self?.lock.withLock { self?.cancelled.append(sentence) } }
            }
            switch answer {
            case .sound(let seconds):
                for _ in 0..<4 { stream.yield(Data(repeating: 0x20, count: Int(seconds * 12_000) / 2 * 2)) }
                stream.finish()
            case .silence:
                stream.yield(Data(count: 9_600))
                stream.finish()
            case .error: stream.finish(throwing: SpeechFailure.engine("a self-test"))
            case .nothing: break
            case .hangs: stream.yield(Data(repeating: 0x20, count: 9_600))
            case .slow(let seconds):
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                    stream.yield(Data(repeating: 0x20, count: 4_800))
                    stream.finish()
                }
            case .breaksOff:
                stream.yield(Data(repeating: 0x20, count: 9_600))
                stream.finish(throwing: SpeechFailure.engine("a self-test"))
            }
        }
    }
}

/// A loudspeaker that only counts. Pieces are over after the time they last.
final class TestSpeaker: SpeechOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var pieces = 0, bytes = 0, flushes = 0, round = 0
    private var busyUntil = 0.0
    /// It never says that a piece was heard; it cannot play.
    var mute = false, broken = false

    var played: Int { lock.withLock { pieces } }
    var seconds: Double { lock.withLock { Double(bytes / 2) / SpeechSound.rate } }
    var flushed: Int { lock.withLock { flushes } }

    func play(_ sound: Data, heard: @escaping @Sendable (Bool) -> Void) {
        if broken { return heard(false) }
        let now = ProcessInfo.processInfo.systemUptime
        let wait: Double = lock.withLock {
            pieces += 1
            bytes += sound.count
            busyUntil = max(busyUntil, now) + SpeechSound.seconds(sound)
            return busyUntil - now
        }
        if !mute { DispatchQueue.global().asyncAfter(deadline: .now() + wait) { heard(true) } }
    }
    func flush() {
        lock.withLock {
            flushes += 1
            busyUntil = 0
        }
    }
}

/// A mouth with two voices and a loudspeaker that make no sound.
@MainActor struct SilentMouth {
    let mouth: Mouth
    let apple = TestVoice(), local = TestVoice(), speaker = TestSpeaker()
    init(_ chosen: SpeechVoice.Engine = .apple, patience: Double = 0.3, coldPatience: Double = 0.3) {
        let (apple, local) = (apple, local)
        mouth = Mouth(
            voices: .init(chosen: { chosen }, engine: { $0 == .apple ? apple : local }, voice: { _, _ in nil }, speed: { 1 }), loudspeaker: speaker,
            echo: EchoGuard(always: { $0 == "stop" }, agrees: { $0 == "yes" }), patience: patience,
            coldPatience: coldPatience)
    }
    func silence(within seconds: Double = 3) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while mouth.busy, Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
        return !mouth.busy
    }
    func sound(within seconds: Double = 3) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !mouth.speaking, Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
        return mouth.speaking
    }
}

// Sentences through the mouth: in order, once each, by the voice that makes a sound.
@MainActor func mouthChecks() async {
    do {
        let t = SilentMouth()
        var changes: [Bool] = [], kinds: Set<SpokenText.Kind> = []
        t.mouth.onSpeaking = { [mouth = t.mouth] on in
            changes.append(on)
            if !on { kinds = mouth.said }
        }
        check(!t.mouth.busy && t.mouth.quietSince == -.infinity, "it has said nothing yet")
        t.mouth.say(["One.", "Two.", "Three."], language: "en-US", as: .answer)
        check(t.mouth.busy && !t.mouth.speaking && t.mouth.quietSince == .infinity, "a sentence is on its way")
        let over = await t.silence()
        check(over && changes == [true, false], "the microphone closes once and opens once: \(changes)")
        check(kinds == [.answer] && t.local.sentences.isEmpty && t.apple.sentences == ["One.", "Two.", "Three."], "each sentence once: \(t.apple.sentences)")
        check(abs(t.speaker.seconds - 3 * (0.05 + SpeechSound.pause)) < 0.01, "all of it was played: \(t.speaker.seconds) s")
        let quiet = t.mouth.quietSince
        check(quiet.isFinite && t.mouth.echo.voice("two three", from: quiet - 0.3, until: quiet + 0.1) == .hover, "and its own words are known")
    }
    // A long first sentence begins with its first clause; the next one is made whole while that plays.
    do {
        let first = "The page lists four plans, and the second one is the cheapest for a small team.", head = "The page lists four plans,"
        let second = "The third one costs more, but it comes with support on weekdays and at night."
        let t = SilentMouth(.local, patience: 2)
        t.local.inParts = true
        t.local.answer("and the second one is the cheapest for a small team.", .slow(0.4))
        var changes: [Bool] = []
        t.mouth.onSpeaking = { changes.append($0) }
        let start = Date()
        t.mouth.say([first, second], language: "en-US", as: .answer)
        let began = await t.sound(), after = Date().timeIntervalSince(start)
        check(began && after < 0.3, "it is heard before the rest is made: \(after) s")
        let over = await t.silence()
        check(
            over && t.local.sentences == [head, "and the second one is the cheapest for a small team.", second] && changes == [true, false],
            "in order, without giving the microphone back: \(t.local.sentences) \(changes)")
        check(t.mouth.echo.voice("plans and the second one", from: t.mouth.quietSince - 0.2, until: t.mouth.quietSince) == .hover, "its words are known as one")
    }
    for (answer, name) in [(TestVoice.Answer.silence, "silence"), (.error, "an error"), (.nothing, "nothing at all")] {
        let t = SilentMouth()
        var log: [String] = []
        t.mouth.onLog = { event, _ in if event != "speechReady" { log.append(event) } }
        t.apple.answer("One.", answer)
        t.mouth.say(["One.", "Two.", "Three."], language: "en-US", as: .answer)
        let over = await t.silence()
        check(
            over && t.local.sentences == ["One.", "Two.", "Three."] && !t.apple.sentences.contains("Three."),
            "\(name): the other voice says it: \(t.local.sentences)")
        check(log == ["speechFellBack"], "and it is logged once: \(log)")
        t.mouth.say(["Four."], language: "en-US", as: .answer)
        _ = await t.silence()
        check(t.apple.sentences.last == "Four.", "the next reply tries the chosen voice again")
    }
    do {
        let t = SilentMouth(.local)
        t.local.answer("One.", .breaksOff)
        t.mouth.say(["One."], language: "en-US", as: .answer)
        let over = await t.silence()
        check(over && t.apple.sentences == ["One."] && t.speaker.flushed == 1, "a sentence that breaks off is cut, and said by the other voice")
    }
    do {
        let t = SilentMouth()
        var changes: [Bool] = [], log: [String] = []
        t.mouth.onSpeaking = { changes.append($0) }
        t.mouth.onLog = { event, _ in log.append(event) }
        t.apple.answer("One.", .error)
        t.local.answer("One.", .silence)
        t.mouth.say(["One.", "Two."], language: "en-US", as: .answer)
        let over = await t.silence()
        check(over && changes.isEmpty && t.speaker.played == 0 && log.last == "speechFailed", "no voice at all: silent, and logged: \(log)")
        t.mouth.say(["Three."], language: "en-US", as: .answer)
        check(!t.mouth.busy, "and not tried again at once")
    }
    do {
        let t = SilentMouth()
        for sentence in ["One.", "Two.", "Three."] {
            t.apple.answer(sentence, .error)
            t.mouth.say([sentence], language: "en-US", as: .answer)
            _ = await t.silence()
        }
        check(
            t.apple.sentences == ["One.", "Two."] && t.local.sentences == ["One.", "Two.", "Three."], "a voice that failed twice is not waited for any more")
        t.local.answer("Four.", .error)
        t.mouth.say(["Four."], language: "en-US", as: .answer)
        _ = await t.silence()
        check(t.apple.sentences.last == "Four.", "it is still there for the other one")
    }
    do {
        let t = SilentMouth()
        t.apple.answer("Long.", .sound(5))
        t.apple.answer("Next.", .nothing)
        t.mouth.say(["Long.", "Next."], language: "en-US", as: .answer)
        check(await t.sound(), "it speaks")
        try? await Task.sleep(nanoseconds: 50_000_000)
        t.mouth.stop()
        check(!t.mouth.busy && t.speaker.flushed == 1 && t.mouth.quietSince.isFinite, "stopped at once")
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(t.apple.stopped.contains("Next."), "and the voice stops its work")
        t.mouth.say(["New."], language: "en-US", as: .answer)
        let over = await t.silence()
        check(over && t.apple.sentences.last == "New." && t.local.sentences.isEmpty, "then it speaks again, whatever the old sentences still call")
    }
    do {
        let t = SilentMouth()
        t.mouth.hold(true)
        t.mouth.say(["One."], language: "en-US", as: .question)
        try? await Task.sleep(nanoseconds: 60_000_000)
        check(!t.mouth.speaking && t.speaker.played == 0, "never over the user")
        t.mouth.hold(false)
        check(t.mouth.speaking, "at once when they are done")
        _ = await t.silence()
    }
    do {
        let t = SilentMouth(), beside = TestSpeaker()
        t.mouth.besideMicrophone = beside
        t.mouth.say(["One."], language: "en-US", as: .answer)
        t.mouth.expects(more: true)
        try? await Task.sleep(nanoseconds: 500_000_000)
        check(beside.played > 0 && t.speaker.played == 0, "with the microphone open, its own player")
        check(t.mouth.speaking, "the rest of the answer is awaited")
        t.mouth.expects(more: false)
        check(!t.mouth.busy, "until there is none")
    }
    do {
        let t = SilentMouth()
        t.speaker.broken = true
        t.mouth.say(["One.", "Two."], language: "en-US", as: .answer)
        check(await t.silence(), "a loudspeaker that cannot play does not keep the microphone closed")
        let deaf = SilentMouth()
        deaf.speaker.mute = true
        deaf.mouth.say(["One."], language: "en-US", as: .answer)
        check(await deaf.silence(within: 6), "nor one that never says it is done")
        let stuck = SilentMouth()
        stuck.speaker.mute = true
        stuck.apple.answer("One.", .hangs)
        stuck.local.answer("One.", .hangs)
        stuck.mouth.say(["One."], language: "en-US", as: .answer)
        check(await stuck.silence(within: 10), "nor both at once: a sentence that never ends, on one that says nothing")
    }
    // The model on this Mac has to load first.
    do {
        let t = SilentMouth(patience: 0.2, coldPatience: 1.5)
        t.apple.answer("Send it?", .error)
        t.local.answer("Send it?", .slow(0.7))
        t.mouth.say(["Send it?"], language: "en-US", as: .question)
        check(await t.sound() && t.local.sentences == ["Send it?"], "Apple's voice failed: the question is read once the model is there")
        _ = await t.silence()
        t.mouth.prepare(language: "en-US")
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(t.local.prepared == ["en-US"], "from then on the model is kept ready")
        t.local.answer("Again?", .slow(0.7))
        t.apple.answer("Again?", .error)
        t.mouth.say(["Again?"], language: "en-US", as: .question)
        let over = await t.silence()
        check(over && t.speaker.played <= 2, "a model that is loaded gets no such time")
    }
    do {
        let t = SilentMouth(patience: 0.2, coldPatience: 0.6)
        var late = 0, log: [String] = []
        t.mouth.onTooLate = { late += 1 }
        t.mouth.onLog = { event, _ in log.append(event) }
        t.apple.answer("One.", .error)
        t.local.answer("One.", .nothing)
        t.mouth.say(["One.", "Two."], language: "en-US", as: .answer)
        t.mouth.say(["Send it?"], language: "en-US", as: .question)
        check(
            await t.sound() && late == 1 && !t.local.sentences.contains("Two."), "what would come too late is dropped, the question behind it is read: \(log)")
        _ = await t.silence()
        t.mouth.say(["Three."], language: "en-US", as: .answer)
        check(t.mouth.busy, "and the voices are tried again at once")
        t.mouth.stop()
    }
    do {
        let t = SilentMouth(.local, patience: 0.2)
        t.local.answer("One.", .slow(1))
        for _ in 0..<3 {
            t.mouth.say(["One."], language: "en-US", as: .answer)
            _ = await t.silence()
        }
        check(
            t.local.sentences.count == 3 && t.apple.sentences.count == 3,
            "a chosen model that still loads is asked each time, and Apple's voice speaks meanwhile")
        t.mouth.prepare(language: "fr-FR")
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(t.local.prepared == ["fr-FR"], "it is loaded ahead when it was chosen")
    }
    do {
        let t = SilentMouth()
        t.mouth.prepare(language: "en-US")
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(t.local.prepared.isEmpty && t.local.released == 0, "with Apple's voice at work, no model is loaded")
        let choice = Choice()
        let mouth = Mouth(
            voices: .init(
                chosen: { choice.engine }, engine: { [apple = t.apple, local = t.local] in $0 == .apple ? apple : local }, voice: { _, _ in nil }, speed: { 1 }),
            loudspeaker: t.speaker, echo: EchoGuard(always: { _ in false }, agrees: { _ in false }))
        mouth.voiceChanged()
        choice.engine = .apple
        mouth.voiceChanged()
        mouth.voiceChanged()
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(t.local.released == 1, "back to Apple's voice: the model is let go, once")
    }
}

@MainActor private final class Choice { var engine = SpeechVoice.Engine.local }
