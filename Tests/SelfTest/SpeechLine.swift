import Foundation
@testable import DiveKit

// The queue of sentences: what is asked for, what plays, and when the microphone opens again.
func speechLineChecks() {
    /// The orders, with the sentences instead of their numbers.
    func told(_ orders: [SpeechLine.Order], _ names: inout [Int: String]) -> [String] {
        orders.map { order in
            switch order {
            case .render(let line, let other):
                names[line.id] = line.text
                return (other ? "other " : "ask ") + line.text
            case .play(let id): return "play " + (names[id] ?? "?")
            case .forget(let id): return "forget " + (names[id] ?? "?")
            case .silence: return "silence"
            case .speaking(let on): return on ? "close" : "open"
            case .gaveUp(let line): return "gave up " + line.text
            }
        }
    }
    /// The number of the last try at a sentence.
    func id(_ text: String, _ names: [Int: String]) -> Int { names.filter { $0.value == text }.keys.max() ?? -1 }

    // Three sentences: the next one is asked for while the first plays, and the microphone opens once, at the end.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        check(told(line.add(["A", "B", "C"], language: "en", kind: .answer), &names) == ["ask A"], "the first one is asked for")
        check(!line.speaking && line.busy, "nothing is heard yet: the microphone is still open")
        let a = id("A", names)
        check(told(line.sounds(a), &names) == ["close", "play A"], "the first sound closes the microphone and plays at once")
        check(told(line.complete(a), &names) == ["ask B"], "the next one is asked for while it plays")
        let b = id("B", names)
        check(told(line.sounds(b), &names).isEmpty, "and waits until it is whole: it may still fail")
        check(told(line.complete(b), &names) == ["play B"], "then follows in the player, without a gap")
        check(told(line.played(b + 1_000), &names).isEmpty, "a number nobody knows changes nothing")
        check(told(line.played(a), &names) == ["ask C"], "one more is asked for, the microphone stays closed")
        check(told(line.played(b), &names).isEmpty && line.speaking, "C is late: the microphone stays closed in between")
        let c = id("C", names)
        check(told(line.sounds(c), &names) == ["play C"] && told(line.played(c), &names).isEmpty, "not over before all its sound has come")
        check(told(line.complete(c) + line.played(c), &names) == ["open"] && !line.busy, "open again after the last one")
        check(told(line.played(c) + line.sounds(a) + line.failed(b), &names).isEmpty, "late calls change nothing")
    }
    // Stop, then a new reply: the old sentences call back late.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = told(line.add(["A", "B"], language: "en", kind: .answer), &names)
        let a = id("A", names)
        _ = told(line.complete(a), &names)
        let b = id("B", names)
        check(told(line.stop(), &names) == ["forget A", "forget B", "silence", "open"], "silence at once, and the microphone opens")
        check(told(line.stop(), &names).isEmpty, "once")
        check(told(line.add(["D"], language: "en", kind: .answer), &names) == ["ask D"], "a new reply")
        check(told(line.played(a) + line.complete(a) + line.sounds(b) + line.failed(a), &names).isEmpty, "the calls of the old one do not touch it")
        check(told(line.stop(), &names) == ["forget D"] && !line.speaking, "stopped before its first sound: the microphone was open all along")
    }
    // The next request, typed while the last result is on its way or being said: it is still told.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = told(line.add(["Done"], language: "en", kind: .done), &names)
        let done = id("Done", names)
        check(told(line.handOver(), &names).isEmpty && line.busy, "“Done” is on its way, and stays")
        check(told(line.add(["Clicking"], language: "en", kind: .step), &names).isEmpty, "the new task's steps wait for it")
        check(told(line.sounds(done), &names) == ["close", "play Done"] && told(line.handOver(), &names).isEmpty, "nor is it cut off once it plays")
        check(told(line.complete(done) + line.played(done), &names) == ["open"], "then Hover is silent")
        _ = told(line.add(["Send it?"], language: "en", kind: .question, waits: true), &names)
        check(told(line.handOver(), &names) == ["forget Send it?"] && !line.busy, "a question of the last task is not asked any more")
        _ = told(line.add(["Which one?"], language: "en", kind: .answer, waits: true), &names)
        let asks = id("Which one?", names)
        _ = told(line.sounds(asks), &names)
        check(told(line.handOver(), &names) == ["forget Which one?", "silence", "open"], "not even when it is being asked")
        _ = told(line.add(["One", "Two"], language: "en", kind: .answer) + line.expects(more: true), &names)
        check(told(line.handOver(), &names).isEmpty && line.lines.map(\.text) == ["One", "Two"], "an answer is read to its end")
        let one = id("One", names)
        _ = told(line.sounds(one) + line.complete(one), &names)
        let two = id("Two", names)
        _ = told(line.complete(two) + line.played(one), &names)
        check(told(line.played(two), &names) == ["open"], "and no more of it is waited for")
        _ = told(line.add(["Scrolling"], language: "en", kind: .step), &names)
        check(told(line.handOver(), &names) == ["forget Scrolling"] && !line.busy, "a step of the last task is old news")
    }
    // A voice without a sound: the other one says the same sentence, once, and keeps the reply.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = told(line.add(["A", "B", "C"], language: "en", kind: .answer), &names)
        let a = id("A", names)
        check(told(line.failed(a), &names) == ["forget A", "other A"], "the other voice takes over")
        check(told(line.sounds(a) + line.failed(a) + line.complete(a), &names).isEmpty, "the first voice comes too late")
        let a2 = id("A", names)
        check(told(line.complete(a2), &names) == ["other B", "close", "play A"], "and says the next sentence too")
        _ = line.complete(id("B", names))
        check(told(line.played(a2), &names) == ["other C"], "and it keeps the word for the rest of the reply")
        _ = line.played(id("B", names))
        _ = line.complete(id("C", names))
        check(told(line.played(id("C", names)), &names) == ["open"], "until Hover is silent")
        check(told(line.add(["D"], language: "en", kind: .answer), &names) == ["ask D"], "the next reply tries the chosen voice again")
    }
    // It breaks off in the middle, or the next one fails while the first plays.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = told(line.add(["A", "B"], language: "en", kind: .answer), &names)
        let a = id("A", names)
        _ = line.sounds(a)
        check(
            told(line.failed(a), &names) == ["silence", "forget A", "other A"],
            "half a sentence is cut and said again: the microphone stays closed")
        check(line.speaking, "closed")
        let a2 = id("A", names)
        check(told(line.complete(a2), &names) == ["other B", "play A"], "said by the other voice")
        check(
            told(line.failed(id("B", names)), &names) == ["gave up B", "forget A", "forget B", "silence", "open"],
            "both voices failed: silent, the text is on the screen")
        check(!line.busy, "and nothing waits")
    }
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = told(line.add(["A", "B"], language: "en", kind: .answer), &names)
        let a = id("A", names)
        _ = told(line.complete(a), &names)
        check(told(line.failed(id("B", names)), &names) == ["forget B", "other B"], "the sentence being heard is not cut when the next one fails")
        check(told(line.failed(a), &names).isEmpty, "a sentence whose sound is complete cannot fail")
    }
    // An answer that is still being written.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        check(line.expects(more: true).isEmpty && !line.busy, "nothing to expect more of")
        _ = told(line.add(["A"], language: "en", kind: .answer), &names)
        _ = line.expects(more: true)
        _ = line.complete(id("A", names))
        check(told(line.played(id("A", names)), &names).isEmpty && line.speaking && line.busy, "the microphone waits for the rest of the answer")
        _ = told(line.add(["B"], language: "en", kind: .answer), &names)
        check(told(line.complete(id("B", names)), &names) == ["play B"], "which goes on without opening it")
        _ = line.played(id("B", names))
        check(told(line.expects(more: false), &names) == ["open"], "and opens it when nothing more comes")
        _ = told(line.add(["C"], language: "en", kind: .answer), &names)
        _ = line.expects(more: true)
        _ = line.complete(id("C", names))
        _ = line.played(id("C", names))
        check(told(line.stop(), &names) == ["silence", "open"], "stopped while it waits for more")
    }
    // Words on steps.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = told(line.add(["1"], language: "en", kind: .step), &names)
        _ = line.complete(id("1", names))
        check(told(line.add(["2"], language: "en", kind: .step), &names) == ["ask 2"], "a step is being said, the next one waits")
        check(told(line.add(["3"], language: "en", kind: .step), &names) == ["forget 2", "ask 3"], "only the newest one")
        check(told(line.add(["A"], language: "en", kind: .answer), &names) == ["forget 3", "ask A"], "an answer goes first")
        check(told(line.add(["4"], language: "en", kind: .step), &names).isEmpty, "a step never waits behind an answer")
        _ = line.stop()
        _ = told(line.add(["5"], language: "en", kind: .step), &names)
        check(told(line.dropSteps(), &names) == ["forget 5"] && !line.busy, "the user took over: the step is not told")
    }
    // The user talks.
    do {
        var line = SpeechLine(), names: [Int: String] = [:]
        _ = line.hold(true)
        check(told(line.add(["A"], language: "en", kind: .answer), &names) == ["ask A"], "the sound is made ready")
        check(told(line.complete(id("A", names)), &names).isEmpty && !line.speaking, "but Hover does not speak over the user")
        check(told(line.hold(false), &names) == ["close", "play A"], "once they are done it does")
        check(line.hold(true).isEmpty && line.speaking, "a sentence under way is not held")
    }
}

// The voice model on this Mac: when it is needed, how long it may take, and what is still worth hearing.
func voiceReadinessChecks() {
    func ask(_ v: VoiceReadiness, _ engine: SpeechVoice.Engine, _ language: String = "en-US", last: Bool = true, midway: Bool = false, at now: Double = 100)
        -> Double
    {
        v.limit(engine, language: language, last: last, midway: midway, at: now)
    }
    var voice = VoiceReadiness(chosen: .apple)
    check(!voice.wantsLocal && ask(voice, .apple) == 6 && ask(voice, .apple, last: false) == 6, "Apple's voices need nothing loaded, and time for both ways")
    check(
        ask(voice, .local) == 20 && ask(voice, .local, last: false) == 4 && ask(voice, .local, midway: true) == 8,
        "a model from cold gets time, if nothing else can speak")
    voice.failed(.apple)
    check(voice.wantsLocal, "Apple's voice failed once: the other one is kept ready")
    voice.worked(.local, language: "en-GB", at: 100)
    check(ask(voice, .local) == 4 && ask(voice, .local, "fr-FR") == 20, "loaded for one language")
    check(ask(voice, .local, at: 100 + VoiceReadiness.staysLoaded + 1) == 20 && VoiceReadiness.refresh < VoiceReadiness.staysLoaded, "and let go when idle")
    check(VoiceReadiness.staysLoaded < LocalRequest.idle, "Hover never counts on a model that the server has let go")
    // The model gives a sentence as a whole: a long one takes longer, more so while the Mac is busy. That is no reason to change voices.
    let long = String(repeating: "word ", count: 20)
    check(
        voice.limit(.local, language: "en", last: false, midway: false, at: 100, text: "Done.") == 4
            && (8...9).contains(voice.limit(.local, language: "en", last: false, midway: false, at: 100, text: long)), "a long sentence gets more time")
    check(
        voice.limit(.local, language: "en", last: false, midway: false, at: 100, text: long + long + long) <= 9
            && voice.limit(.apple, language: "en", last: false, midway: false, at: 100, text: long) == 6,
        "but the other voice still speaks before the sentence is old, and Apple's voices need none")
    voice.failed(.local)
    check(ask(voice, .local) == 20, "a server that died has to load again")
    check(!voice.choose(.apple), "Apple was the choice all along")
    check(!voice.choose(.local) && voice.wantsLocal, "the user chose the model")
    voice.worked(.local, language: "en", at: 100)
    check(voice.choose(.apple) && !voice.wantsLocal && ask(voice, .local) == 20, "back to Apple's voices: it is let go, and Apple's get another chance")
    check(!voice.choose(.apple), "once")
    func line(_ kind: SpokenText.Kind, waits: Bool = false) -> SpeechLine.Line { .init(id: 1, text: "", language: "en", kind: kind, waits: waits, since: 100) }
    for (kind, seconds) in [(SpokenText.Kind.step, 3.0), (.done, 6), (.answer, 12), (.aside, 12), (.error, 12)] {
        check(
            VoiceReadiness.isWorthSaying(line(kind), at: 100 + seconds) && !VoiceReadiness.isWorthSaying(line(kind), at: 101 + seconds),
            "\(kind) is news for \(seconds) s")
    }
    check(
        VoiceReadiness.isWorthSaying(line(.question, waits: true), at: 1_000) && VoiceReadiness.isWorthSaying(line(.answer, waits: true), at: 1_000),
        "a question that waits is always asked")

    // What comes too late goes, the questions stay.
    var queue = SpeechLine()
    _ = queue.add(["A", "B"], language: "en", kind: .answer)
    let first = queue.lines[0].id
    _ = queue.add(["Send it?"], language: "en", kind: .question, waits: true)
    let orders = queue.tooLate(first)
    check(queue.lines.map(\.text) == ["Send it?"] && orders.first == .forget(first), "an answer that is too late makes room for the question: \(orders)")
    check(queue.tooLate(first).isEmpty, "once")
    // "Done" of the last request comes too late: the answer to the next one, behind it, is still said.
    var next = SpeechLine()
    _ = next.add(["Done"], language: "en", kind: .done)
    let done = next.lines[0].id
    check(next.isCurrent(done), "about the request under way")
    _ = next.handOver()
    _ = next.add(["You have", "two meetings"], language: "en", kind: .answer)
    check(!next.isCurrent(done) && next.isCurrent(next.lines[1].id), "about the one before, and about this one")
    _ = next.tooLate(done)
    check(next.lines.map(\.text) == ["You have", "two meetings"], "the next answer stays: \(next.lines.map(\.text))")
    _ = next.tooLate(next.lines[0].id)
    check(!next.busy, "an answer that is too late goes as a whole")
    _ = queue.failed(queue.lines[0].id)
    check(queue.lines.first?.waits == true, "the other voice knows that it waits")
    check(!queue.tooLate(queue.lines[0].id).isEmpty && !queue.busy, "a question that no voice could ask leaves the queue empty")
}

// Hover's own voice in the microphone.
func echoGuardChecks() {
    let refusals: Set<String> = ["stop", "no", "non"], yes: Set<String> = ["yes", "oui", "send it", "ok"]
    func key(_ s: String) -> String { EchoGuard.words(s).joined(separator: " ") }
    func isEcho(_ echo: EchoGuard, _ words: String, _ from: Double, _ until: Double) -> Bool { echo.voice(words, from: from, until: until) != .user }
    func heard(_ says: [String], from: Double = 10, until: Double? = 14) -> EchoGuard {
        var echo = EchoGuard(always: { refusals.contains(key($0)) }, agrees: { yes.contains(key($0)) })
        for text in says { echo.says(text, at: from) }
        if let until { echo.silent(at: until) }
        return echo
    }
    let meetings = heard(["You have three meetings today.", "The first is at nine, with Paul."])
    for (words, from, until, echo) in [
        ("You have three meetings today", 10.2, 12.0, true), ("you have free meeting to day", 10.2, 12.0, true),  // misheard
        ("three meetings", 12, 14.3, true), ("with Paul.", 14, 14.4, true),  // the end of it, still in the room
        ("what about tomorrow", 12, 13.4, false), ("tell me about the first one", 13.5, 15, false),  // over Hover, in other words
        ("three meetings today really", 13.5, 15.4, false),  // the voice went on after Hover's: the user's
        ("the first is at nine with Paul", 15, 17, true), ("with Paul", 15, 15.6, false),  // a late speaker says it all; an answer repeats a word or two
        ("you have three meetings today the first", 19, 21, false),  // long over
        ("hm", 12, 12.4, true), ("stop", 12, 12.4, false), ("No!", 12, 12.4, false), ("stop", 14.1, 14.4, false), ("", 12, 13, false), ("…", 12, 13, false),
        ("open Safari", 5, 6, false),
    ] { check(isEcho(meetings, words, from, until) == echo, "“\(words)” at \(from) \(echo ? "is" : "is not") Hover's voice") }

    let asks = heard(["Shall I send it? Say yes."])
    check(isEcho(asks, "yes", 14.1, 14.4) && isEcho(asks, "Yes.", 15.5, 15.9), "a yes that Hover just said is no answer")
    check(!isEcho(asks, "yes", 18.1, 18.4), "later it is")
    check(!isEcho(heard(["Send this email to Camille?"]), "yes", 14.1, 14.4), "a quick yes to a question without the word is one")
    check(isEcho(heard(["Send this email to Camille?"]), "yes", 13.5, 13.9), "but a sound under the question is not sure enough")
    check(isEcho(heard(["Shall I send it?"]), "send it", 13.9, 14.4), "the end of the question is no order")
    check(isEcho(heard(["Still talking about the weather"], until: nil), "about the weather", 12, 13), "while it speaks")
    check(!isEcho(heard([]), "yes", 1, 2), "Hover said nothing")
    check(isEcho(heard(["会議は三つあります"]), "会議は三つ", 11, 12.5) && !isEcho(heard(["会議は三つあります"]), "明日はどう", 11, 12.5), "without spaces")
    check(EchoGuard.words("L’été, à 9:30 !") == ["l", "ete", "a", "9", "30"], "words are compared without marks and accents")
    check(
        meetings.voice("hm", from: 12, until: 12.4) == .unclear && meetings.voice("three", from: 12, until: 12.4) == .hover,
        "a short sound is not held against it")
    // Two speeches: the words of the first are not those of the second.
    var two = heard(["The red one."])
    two.says("Which size?", at: 30)
    two.silent(at: 31)
    check(!isEcho(two, "the red one", 30.2, 31.2) && isEcho(two, "which size", 30.2, 31.2), "each speech at its own time")
}

// The sound of a sentence, in pieces of any size.
func speechSoundChecks() {
    func data(_ samples: [Int16]) -> Data { samples.reduce(into: Data()) { $0 += [UInt8(truncatingIfNeeded: $1), UInt8(truncatingIfNeeded: $1 >> 8)] } }
    func samples(_ data: Data) -> [Int16] { stride(from: 0, to: data.count, by: 2).map { Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8) } }
    /// The whole of a sound, given in pieces of `size` bytes.
    func shaped(_ sound: [Int16], size: Int) -> (out: [Int16], audible: Bool) {
        var speech = SpeechSound(), out = Data()
        let all = data(sound)
        for start in stride(from: 0, to: all.count, by: size) { out += speech.add(all[start..<min(all.count, start + size)]) }
        out += speech.end()
        return (samples(out), speech.audible)
    }
    let quiet = [Int16](repeating: 0, count: 12_000), word = (0..<6_000).map { $0 % 2 == 0 ? Int16(8_000) : -8_000 }
    let pause = Int(SpeechSound.pause * SpeechSound.rate)
    let whole = shaped(quiet + word + quiet + word + quiet, size: 100_000).out
    check(
        whole.count == 480 + 6_000 + 12_000 + 6_000 + pause, "half a second of silence before and after goes, a pause between two words stays: \(whole.count)")
    for size in [1, 3, 1_001, 4_096] { check(shaped(quiet + word + quiet + word + quiet, size: size).out == whole, "the same in pieces of \(size) bytes") }
    let bare = shaped(word, size: 4_096).out
    check(bare.count == 6_000 + pause, "a pause is added where the voice leaves none")
    check(bare[0] == 0 && abs(bare[60]) == 4_000 && abs(bare[3_000]) == 8_000 && abs(bare[5_940]) < 4_100 && bare[5_999] == 0, "it fades in and out")
    let none = shaped(quiet, size: 4_096), faint = shaped([Int16](repeating: 5, count: 9_000), size: 4_096)
    check(none.out.isEmpty && !none.audible && faint.out.isEmpty && !faint.audible, "nothing to hear is no sound")
    check(shaped([], size: 1).out.isEmpty && shaped([900], size: 1).out.count == 1 + pause, "nothing, and next to nothing")
    var speech = SpeechSound()
    check(speech.add(data(quiet + word)).count / 2 == 480 + 6_000 - 120 && speech.audible, "played as it comes, but for the last moment")
    check(abs(SpeechSound.seconds(data(quiet)) - 0.5) < 1e-9, "its length")
}
