import AVFAudio
import AppKit
@testable import DiveKit

// Which voice reads, and its sound as Hover plays it. No voice is loaded.
func voiceChoiceChecks() {
    func voice(_ id: String, _ language: String, _ quality: Int, usual: Bool = false) -> VoiceChoice {
        .init(id: id, language: language, quality: quality, usual: usual)
    }
    let installed = [
        voice("samantha", "en-US", 1, usual: true), voice("daniel", "en-GB", 1, usual: true), voice("alex", "en-US", 1),
        voice("com.apple.eloquence.en-US.Rocko", "en-US", 1), voice("com.apple.speech.synthesis.voice.Fred", "en-US", 1), voice("thomas", "fr-FR", 1),
        voice("audrey", "fr-FR", 3), voice("amelie", "fr-CA", 2), voice("nora", "nb-NO", 1), voice("com.apple.eloquence.fi-FI.Reed", "fi-FI", 1),
    ]
    for (language, id) in [
        ("en-US", "samantha"), ("en_GB", "daniel"), ("en-AU", "daniel"), ("fr-FR", "audrey"), ("fr-CA", "audrey"), ("no", "nora"),
        ("fi-FI", "com.apple.eloquence.fi-FI.Reed"), ("de-DE", nil),
    ] as [(String, String?)] {
        let best = VoiceChoice.best(of: installed, for: language)
        check(best == id, "\(language) is read by \(best ?? "nobody")")
    }
    check(VoiceChoice.best(of: installed + [voice("ava", "en-AU", 3)], for: "en-US") == "ava", "a premium voice the user installed, even of another region")
}

@MainActor func appleSoundChecks() {
    check(
        AppleVoices.rate(1) == AVSpeechUtteranceDefaultSpeechRate && AppleVoices.rate(0.5) < AppleVoices.rate(0.8)
            && AppleVoices.rate(1.2) < AppleVoices.rate(2)
            && AppleVoices.rate(2) <= AVSpeechUtteranceMaximumSpeechRate && AppleVoices.rate(0.5) >= AVSpeechUtteranceMinimumSpeechRate,
        "speeds in Apple's scale")
    /// A tone of 440 Hz as a voice may give it, in pieces → samples at 24 kHz.
    func converted(_ kind: AVAudioCommonFormat, rate: Double, channels: UInt32 = 1, interleaved: Bool = false) -> [Int16]? {
        guard let format = AVAudioFormat(commonFormat: kind, sampleRate: rate, channels: channels, interleaved: interleaved) else { return nil }
        var converter = SpeechConverter(), out = Data(), at = 0
        while at < Int(rate) {
            let frames = min(1_000, Int(rate) - at), buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
            buffer.frameLength = AVAudioFrameCount(frames)
            for c in 0..<Int(channels) {
                for i in 0..<frames {
                    let value = sin(2 * .pi * 440 * Double(at + i) / rate) * 0.5
                    let (channel, index) = interleaved ? (0, i * Int(channels) + c) : (c, i)
                    if kind == .pcmFormatInt16 {
                        buffer.int16ChannelData![channel][index] = Int16(value * 32_767)
                    } else {
                        buffer.floatChannelData![channel][index] = Float(value)
                    }
                }
            }
            guard let piece = converter.add(buffer) else { return nil }
            out += piece
            at += frames
        }
        out += converter.end()
        return stride(from: 0, to: out.count - 1, by: 2).map { Int16(bitPattern: UInt16(out[$0]) | UInt16(out[$0 + 1]) << 8) }
    }
    for (kind, rate, channels, interleaved) in [
        (AVAudioCommonFormat.pcmFormatInt16, 22_050.0, UInt32(1), true), (.pcmFormatInt16, 16_000, 1, false), (.pcmFormatFloat32, 22_050, 1, false),
        (.pcmFormatFloat32, 24_000, 1, false), (.pcmFormatFloat32, 48_000, 2, false), (.pcmFormatInt16, 44_100, 2, true),
    ] {
        let samples = converted(kind, rate: rate, channels: channels, interleaved: interleaved) ?? []
        let middle = samples.dropFirst(2_000).dropLast(2_000), peak = middle.map { abs(Int($0)) }.max() ?? 0
        let crossings = zip(middle, middle.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        let seconds = Double(middle.count) / 24_000
        check(
            abs(samples.count - 24_000) < 300 && (15_000...17_500).contains(peak) && abs(Double(crossings) / max(seconds, 0.001) - 440) < 3,
            "a voice in \(kind.rawValue) at \(rate) Hz × \(channels): \(samples.count) samples, peak \(peak), \(crossings) waves in \(seconds) s")
    }
    let sound = Data([0x00, 0x40, 0x00, 0xC0])
    let buffer = SpeechPlayer.buffer(sound)
    check(buffer?.frameLength == 2 && buffer?.floatChannelData?[0][0] == 0.5 && buffer?.floatChannelData?[0][1] == -0.5, "as the player takes it")
    check(SpeechPlayer.buffer(Data()) == nil, "nothing to play")
}

// What the agent says, with a mouth that makes no sound.
@MainActor func aloudChecks() async {
    let defaults = UserDefaults.standard, keys = ["talk", "voiceReplies", "bargeIn"], previous = keys.map { defaults.object(forKey: $0) }
    defer { for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) } }
    for key in keys { defaults.removeObject(forKey: key) }

    /// An agent that can speak. Its voices only note the sentences.
    func speaker(_ talk: Talk = .normal) -> (agent: Agent, silent: SilentMouth) {
        Preferences.talk = talk
        let agent = Agent(), silent = SilentMouth(patience: 5)
        _ = agent.connect("offline")
        agent.settings.voiceReplies = true
        agent.aloud.use(silent.mouth)
        return (agent, silent)
    }
    func said(_ silent: SilentMouth) async -> [String] {
        _ = await silent.silence()
        return silent.apple.sentences
    }

    do {
        let agent = Agent()
        check(agent.settings.voiceReplies && !agent.speaksAloud, "voice replies are on by default, and only the app speaks")
        let silent = SilentMouth()
        agent.aloud.use(silent.mouth)
        agent.speaksAloud = false
        agent.emit(0, .failed("Something broke"))
        agent.emit(0, .completed)
        agent.aloud.write("One sentence. And more")
        agent.aloud.say("Send it?", as: .question)
        check(!silent.mouth.busy, "an agent of a self-test or a bench says nothing")
    }
    let answer = "You have three meetings. The first is at nine. The last is at five."
    for (talk, expected) in [
        (Talk.quiet, [[], [], ["Something broke."]]),
        (.normal, [["You have three meetings.", "The first is at nine."], ["Done."], ["Something broke."]]),
        (.chatty, [["You have three meetings.", "The first is at nine.", "The last is at five."], ["Done."], ["Something broke."]]),
    ] {
        for (phase, sentences) in zip([Agent.Phase.finished(answer), .completed, .failed("Something broke.")], expected) {
            let (agent, silent) = speaker(talk)
            agent.emit(0, phase)
            let heard = await said(silent)
            check(heard == sentences, "\(talk), \(phase): \(heard)")
        }
    }
    // The next request comes while “Done” is still on its way: it is said all the same. Not when the user stops Hover or starts to talk.
    for (next, expected) in [({ $0.nextRequest() }, 1), ({ $0.stop(nil) }, 0), ({ $0.stop("Stopped") }, 0)] as [((Agent) -> Void, Int)] {
        let (agent, silent) = speaker()
        silent.apple.answer("Done.", .slow(0.2))
        agent.emit(0, .completed)
        next(agent)
        let over = await silent.silence()
        let heard = silent.speaker.played > 0 ? 1 : 0
        check(over && heard == expected && !silent.mouth.busy, "“Done” is heard \(expected) times, then it is quiet: \(silent.speaker.played), \(over)")
    }
    // The user began to talk while it was on its way: a request from elsewhere does not make Hover talk over them.
    let (agent, silent) = speaker()
    silent.apple.answer("Done.", .slow(0.2))
    agent.emit(0, .completed)
    agent.aloud.userTalks(true)
    agent.nextRequest()
    check(!silent.mouth.busy, "nothing is left to say")
    _ = await silent.silence()
    check(silent.speaker.played == 0, "and nothing is said: \(silent.speaker.played)")
    for stop in ["Stopped", InputDriver.interrupted] {
        let (agent, silent) = speaker()
        agent.emit(0, .failed(stop))
        check(!silent.mouth.busy, "a stop is not told: \(stop)")
    }
    do {
        let (agent, silent) = speaker(.chatty)
        agent.emit(0, .caption("Click · Dark mode"))
        agent.emit(0, .caption("Keys · cmd+a"))
        let heard = await said(silent)
        check(heard == ["Clicking Dark mode."], "chatty: a few words on a step: \(heard)")
        let (other, quiet) = speaker()
        other.emit(0, .caption("Click · Dark mode"))
        check(!quiet.mouth.busy, "normal: none")
    }

    // The first sentence is said while the answer is being written; the rest once, at its end.
    do {
        let (agent, silent) = speaker()
        for end in answer.indices { agent.aloud.write(String(answer[...end])) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(silent.apple.sentences == ["You have three meetings."], "said before the answer is complete: \(silent.apple.sentences)")
        agent.emit(0, .finished(answer))
        let heard = await said(silent)
        check(heard == ["You have three meetings.", "The first is at nine."], "and never twice: \(heard)")
    }

    // Silence.
    do {
        let (agent, silent) = speaker()
        silent.apple.answer("You have three meetings.", .sound(5))
        agent.aloud.write("You have three meetings. The")
        check(await silent.sound(), "it speaks")
        check(agent.aloud.silences(at: 100) && !silent.mouth.busy, "Esc silences it")
        check(agent.aloud.silences(at: 100) && !agent.aloud.silences(at: 101), "the same key press for whoever asks, and only while it speaks")
        agent.emit(0, .finished(answer))
        check(!silent.mouth.busy, "the rest of that answer is not said")
        agent.emit(0, .finished("Another one."))
        let heard = await said(silent)
        check(heard.last == "Another one.", "the next one is")
    }
    for (name, stop) in [
        ("stop", { $0.stop("Stopped") }), ("the button", { $0.stopTask("Stopped with the button") }), ("“stop”", { $0.turn("stop", gen: 0) }),
        (
            "typed words",
            {
                ($0.running, $0.busy, $0.settings.asides) = (true, true, false)
                $0.steer("no, the other window")
            }
        ),
    ] as [(String, @MainActor (Agent) -> Void)] {
        let (agent, silent) = speaker()
        silent.apple.answer("Long.", .sound(5))
        agent.emit(0, .finished("Long."))
        _ = await silent.sound()
        stop(agent)
        check(!silent.mouth.speaking, "silenced by \(name)")
        agent.stop(nil)
    }

    // An approval read aloud: a yes counts once the question is over, a no at any time.
    func asking(_ words: String, after: Bool) async -> (answer: UserAsk.Answer?, silent: SilentMouth) {
        let (agent, silent) = speaker(.quiet)
        let question = UserAsk.Question(text: "Send this email to Camille?", detail: "", point: nil, french: false, effect: .send)
        silent.apple.answer(question.text, .sound(after ? 0.05 : 5))
        agent.asks.onChange = { _ in }
        var answer: UserAsk.Answer?
        let asked = Task { @MainActor in answer = await agent.asks.ask(question) }
        while agent.asks.question == nil { await Task.yield() }
        agent.aloud.say(question.text, as: .question, french: false)
        if after { _ = await silent.silence() } else { _ = await silent.sound() }
        agent.turn(words, gen: 0, saidAt: ProcessInfo.processInfo.systemUptime)
        try? await Task.sleep(nanoseconds: 50_000_000)
        let given = answer
        agent.asks.answer(false)
        await asked.value
        agent.stop(nil)
        return (given, silent)
    }
    let over = await asking("Hover, yes", after: true), under = await asking("yes", after: false), no = await asking("no", after: false)
    check(over.answer == .yes, "a yes after the question: \(over.answer.map { "\($0)" } ?? "none")")
    check(under.answer == nil, "a yes under the question is none: \(under.answer.map { "\($0)" } ?? "none")")
    check(under.silent.apple.sentences.count == 2, "and it is asked once more: \(under.silent.apple.sentences)")
    check(no.answer == .no, "a no is a no at any time: \(no.answer.map { "\($0)" } ?? "none")")
    do {
        let (agent, silent) = speaker()
        agent.emit(0, .finished("The total is 31.50 euros. Shall I place the order?"))
        _ = await silent.sound()
        let now = ProcessInfo.processInfo.systemUptime
        check(agent.wait.order(at: now) != nil, "the question about an order is open")
        agent.turn("yes", gen: 0, saidAt: now)
        check(!agent.busy, "a yes while Hover still reads it places nothing")
        agent.stop(nil)
    }
    do {
        var doubt = Doubt()
        _ = doubt.leave("open the second one", .unsure, at: 100)
        check(
            doubt.answer("yes", at: 101, early: true) == .early && doubt.answer("yes", at: 103) == .take("open the second one"), "the same for “Talking to me?”"
        )
        _ = doubt.leave("open the second one", .unsure, at: 100)
        check(doubt.answer("no", at: 101, early: true) == .leave, "a no counts")
    }
    // "Undo that" is told once: the end of the request says it.
    do {
        let (agent, silent) = speaker(.chatty)
        agent.settings.addressedCheck = false
        agent.executor.standIn = { _ in }
        var told: [String] = []
        agent.onPhase = { if case .finished(let text) = $0 { told.append(text) } }
        agent.turn("undo that", gen: 0)
        for _ in 0..<100 where told.isEmpty { try? await Task.sleep(nanoseconds: 10_000_000) }
        let heard = await said(silent)
        check(told.count == 1 && !heard.isEmpty && Set(heard).count == heard.count, "said once: \(heard)")
        agent.stop(nil)
    }
}
