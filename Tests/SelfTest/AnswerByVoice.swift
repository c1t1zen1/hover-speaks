import AppKit
@testable import DiveKit

/// A typed task that holds an action until the user says yes, and a microphone that opens without one.
@MainActor private final class HeldTask {
    static let request = "send the draft to Camille"
    let agent = Agent()
    /// What the open microphone hears goes through these.
    private(set) var ears: Ears?
    private(set) var voice: VoiceIO?
    private(set) var opened = 0
    /// Why the microphone does not open.
    var trouble: String?
    /// The microphone takes this long to open (s).
    var opensIn = 0.0
    /// What the first request ends with, when it holds no action.
    var reply: String?
    private(set) var requests: [String] = [], answers: [UserAsk.Answer] = [], told: [String?] = []
    /// The typed task was cancelled.
    private(set) var cut = false
    /// The task has nothing left to do.
    var over = false
    /// What the held action would do.
    var effect: ActionGate.Effect? = .send

    init() {
        agent.settings.voiceReplies = false; agent.settings.asides = false; agent.settings.addressedCheck = false
        agent.settings.wakeWord = false; agent.settings.stream = false
        agent.asks.onChange = { _ in }
        agent.onMicrophone = { [unowned self] in told.append($0) }
        agent.opens = { [unowned self] ears, voice in
            opened += 1
            if opensIn > 0 { try? await Task.sleep(nanoseconds: UInt64(opensIn * 1e9)) }
            if let trouble { throw InputError(trouble) }
            (self.ears, self.voice) = (ears, voice)
        }
        agent.rehearsal = { [unowned self] request, _ in
            requests.append(request)
            guard requests.count == 1 else { return .answered("Done too.") }
            if let reply { return .answered(reply) }
            answers.append(await agent.asks.ask(.init(text: "Send this email to Camille?", detail: "", point: nil, french: false, effect: effect)))
            while !over, !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000) }
            cut = Task.isCancelled
            return cut ? .aborted : .answered("Done.")
        }
    }

    func until(_ ready: @MainActor () -> Bool) async {
        let end = Date().addingTimeInterval(1)
        while !ready(), Date() < end { try? await Task.sleep(nanoseconds: 2_000_000) }
    }
    /// Long enough for whatever would follow, if something did.
    func pause() async { try? await Task.sleep(nanoseconds: 30_000_000) }

    /// The task waits for its yes.
    func asking() async -> HeldTask {
        agent.start(Self.request)
        await until { agent.asks.question != nil }
        return self
    }
    /// And the user has pressed the shortcut.
    func listening() async -> HeldTask {
        _ = await asking()
        agent.startVoice()
        await until { agent.voiceActive }
        return self
    }
    /// The microphone was open before the question: whoever is in the room can be heard. The task was said, not typed.
    func inTheRoom(_ effect: ActionGate.Effect? = .send) async -> HeldTask {
        self.effect = effect
        agent.settings.turnSettle = 0
        agent.startVoice()
        await until { agent.voiceActive }
        // Without the words as they come: the stand-in for the task does not wait for the end of the turn.
        ears?.onSpeechStart?()
        ears?.onTurn?(Self.request)
        await until { agent.asks.question != nil }
        await pause()  // words said at once would go on with the request
        return self
    }
    /// The task waits as before: nothing answered it, and nothing ended it.
    var waits: Bool { agent.asks.question != nil && answers.isEmpty && !cut && agent.running && agent.busy && requests == [Self.request] }

    func say(_ words: String) {
        ears?.onSpeechStart?()
        ears?.onPartial?(words)
        ears?.onTurn?(words)
    }
    func end() async {
        over = true
        agent.asks.answer(false)
        agent.stop(nil)
        await pause()
    }
}

/// The talk shortcut, pressed while a typed task waits for a yes or a no: it listens for the answer, and the task goes on.
@MainActor func answerByVoiceChecks() async {
    await heldActionChecks()
    await roomChecks()
    await ownYesChecks()
    await shownHowChecks()

    for (words, answer) in [("Yes, go ahead.", UserAsk.Answer.yes), ("Yes", .yes), ("No.", .no), ("Don't send it", .no)] {
        let held = await HeldTask().asking()
        held.agent.startVoice()
        check(held.waits, "the press alone answers nothing")
        await held.until { held.agent.voiceActive }
        check(held.waits && held.agent.voiceActive && held.opened == 1, "“\(words)”: the microphone is open, the question too")
        check(held.agent.currentRequest == HeldTask.request && held.agent.askedRequest == HeldTask.request, "the request stays the one that was typed")
        held.say(words)
        await held.until { !held.answers.isEmpty }
        check(held.answers == [answer], "“\(words)” is a \(answer): \(held.answers)")
        await held.pause()
        check(!held.cut && held.agent.busy && held.requests.count == 1, "“\(words)” keeps the task, and starts no other: \(held.requests)")
        await held.end()
    }

    // Neither silence, nor a cough, nor the closed microphone is an answer.
    do {
        let held = await HeldTask().listening()
        await held.pause()
        held.ears?.onSpeechStart?()
        held.ears?.onSpeechDropped?()
        await held.pause()
        check(held.waits && held.agent.voiceActive, "silence and a cough answer nothing")
        let ears = held.ears
        ears?.onSpeechStart?()
        check(held.agent.closeMicrophone(), "the shortcut again closes the microphone alone")
        ears?.onTurn?("Yes, go ahead.")
        await held.pause()
        check(held.waits && !held.agent.voiceActive, "the question stays open, and words that come too late do not answer it: \(held.answers)")
        check(held.agent.currentRequest == HeldTask.request, "it is a typed task again")
        held.agent.startVoice()
        await held.until { held.agent.voiceActive }
        check(held.waits && held.opened == 2, "the shortcut opens it once more")
        _ = held.agent.closeMicrophone()
        held.agent.asks.answer(true)
        await held.until { !held.answers.isEmpty }
        held.over = true
        await held.until { !held.agent.running }
        check(held.answers == [.yes] && !held.cut && !held.agent.running, "the button still answers, and the task ends like a typed one")
        await held.end()
    }

    // The microphone closes after the answer: the task that was typed goes on.
    do {
        let held = await HeldTask().listening()
        held.say("Yes")
        await held.until { !held.answers.isEmpty }
        check(held.agent.closeMicrophone(), "closed during the task")
        await held.pause()
        check(held.answers == [.yes] && !held.cut && held.agent.busy && !held.agent.voiceActive, "the task goes on without it")
        await held.end()
    }

    // Other words do what they do in a voice session.
    do {
        let held = await HeldTask().listening()
        held.say("Yes, but to Paul")
        await held.until { !held.answers.isEmpty }
        await held.pause()
        check(held.answers == [.words] && !held.cut && held.agent.busy, "a correction holds the action and goes into the task: \(held.answers)")
        await held.end()
    }
    do {
        let held = await HeldTask().listening()
        held.say("Find the trains to Lyon")
        await held.until { held.requests.count == 2 && !held.agent.busy }
        await held.pause()
        check(
            held.answers == [.no] && held.cut && held.requests.last?.contains("trains to Lyon") == true
                && held.requests.last?.contains(HeldTask.request) == true,
            "another task takes the place of the typed one, and knows it: \(held.requests)")
        check(held.agent.voiceActive && held.agent.running && !held.agent.busy, "Hover still listens after it")
        await held.end()
    }
    do {
        let held = await HeldTask().listening()
        held.say("Stop")
        await held.until { !held.answers.isEmpty }
        await held.pause()
        check(held.answers == [.no] && held.cut && held.agent.voiceActive && !held.agent.busy, "“stop” ends the task, not the microphone")
        await held.end()
    }

    // The task ends: Hover goes on listening, and the shortcut closes the microphone as it always did.
    do {
        let held = await HeldTask().listening()
        held.say("Yes")
        held.over = true
        await held.until { !held.agent.busy }
        await held.pause()
        check(held.agent.voiceActive && held.agent.running, "the microphone stays on after the task")
        check(!held.agent.closeMicrophone(), "with no typed task under way, the shortcut stops as before")
        held.say("What about the trains to Lyon?")
        await held.until { held.requests.count == 2 }
        check(held.requests.last == "What about the trains to Lyon?", "the next words are a request: \(held.requests)")
        await held.end()
        check(!held.agent.voiceActive && !held.agent.running, "a stop ends it all")
    }

    // The microphone does not open, or is lost: the question waits.
    do {
        let held = HeldTask()
        held.trouble = "Microphone access is off"
        _ = await held.asking()
        held.agent.startVoice()
        await held.until { !held.told.isEmpty }
        check(
            held.waits && !held.agent.voiceActive && held.told == ["Microphone access is off"],
            "no microphone: Hover says why, and the question stays: \(held.told)")
        held.trouble = nil
        held.agent.startVoice()
        await held.until { held.agent.voiceActive }
        check(held.waits && held.opened == 2, "the next press tries again")
        let lost = held.voice
        lost?.onLost?("The microphone stopped")
        await held.until { !held.agent.voiceActive }
        check(held.waits && held.told.last == "The microphone stopped", "a lost microphone answers nothing either: \(held.told)")
        // The first one calls back late, when another is open.
        held.agent.startVoice()
        await held.until { held.agent.voiceActive }
        lost?.onLost?("The microphone stopped")
        await held.pause()
        check(held.waits && held.agent.voiceActive, "the one before it closes nothing")
        await held.end()
    }

    // Pressed twice before the microphone is open; answered with the button meanwhile; stopped meanwhile.
    do {
        let held = HeldTask()
        held.opensIn = 0.05
        _ = await held.asking()
        held.agent.startVoice()
        await held.until { held.opened == 1 }
        held.agent.startVoice()
        await held.until { held.agent.voiceActive }
        check(held.waits && held.opened == 1, "a second press while it opens changes nothing: \(held.opened)")
        await held.end()
    }
    do {
        let held = HeldTask()
        held.opensIn = 0.05
        _ = await held.asking()
        held.agent.startVoice()
        held.agent.asks.answer(true)
        held.over = true
        await held.until { !held.agent.busy }
        await held.until { held.agent.voiceActive }
        check(!held.cut && held.agent.voiceActive && held.agent.running, "the task was over before the microphone opened: Hover listens for the next request")
        await held.end()
    }
    do {
        let held = HeldTask()
        held.opensIn = 0.05
        _ = await held.asking()
        held.agent.startVoice()
        await held.until { held.opened == 1 }
        held.agent.stop("Stopped")
        try? await Task.sleep(nanoseconds: 80_000_000)
        check(held.answers == [.no] && held.cut && !held.agent.voiceActive && !held.agent.running, "a stop meanwhile: the microphone does not open")
        await held.end()
    }

    // Push to talk opens the microphone the same way.
    do {
        let held = await HeldTask().asking()
        held.agent.holdToTalk(true)
        check(held.waits, "the held shortcut keeps the task too")
        held.agent.cancelHold()
        await held.until { held.agent.voiceActive }
        check(held.waits && held.agent.voiceActive, "and a short tap answers nothing")
        held.say("Yes")
        await held.until { !held.answers.isEmpty }
        check(held.answers == [.yes] && !held.cut, "a yes said after it does")
        await held.end()
    }

    // With no question open, a press ends the typed task and starts a conversation, as before.
    do {
        let held = await HeldTask().asking()
        held.agent.asks.answer(true)
        await held.until { !held.answers.isEmpty }
        held.agent.startVoice()
        await held.until { held.agent.voiceActive }
        await held.until { held.cut }
        check(held.cut && held.agent.voiceActive && !held.agent.busy && held.agent.currentRequest == nil, "no question: a new voice session")
        await held.end()
    }

    // Hover is reading the question aloud: the press silences it, so that the yes is not taken for one that came too early.
    do {
        let held = HeldTask(), silent = SilentMouth(patience: 5), question = "Send this email to Camille?"
        held.agent.settings.voiceReplies = true
        held.agent.aloud.use(silent.mouth)
        silent.apple.answer(question, .sound(5))
        _ = await held.asking()
        held.agent.aloud.say(question, as: .question, french: false)
        _ = await silent.sound()
        held.agent.startVoice()
        await held.until { held.agent.voiceActive }
        check(held.waits && !silent.mouth.speaking, "the press silences the question")
        held.say("Yes")
        await held.until { !held.answers.isEmpty }
        check(held.answers == [.yes] && silent.apple.sentences == [question], "and the yes counts: \(held.answers), \(silent.apple.sentences)")
        await held.end()
    }
}

/// The same through the real work loop: the very key that was held is pressed after a spoken yes, and not after a no.
@MainActor private func heldActionChecks() async {
    let screen = Frame(jpeg: Data(), pixelSize: CGSize(width: 1000, height: 1000), bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    for (words, keys) in [("Yes, go ahead.", ["press return"]), ("No.", [])] {
        let held = HeldTask(), agent = held.agent
        _ = agent.connect("offline")
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false; agent.settings.judgeRisky = false; agent.settings.clickGuard = false; agent.settings.taskEvidence = false
        agent.settings.maxSteps = 3
        agent.windowInFront = { "Slack" }
        agent.guardrail.focus = { _ in .init(kind: .chat, label: "Message Camille", oneLine: false) }
        agent.pictures = { screen }
        var sent: [String] = [], calls = 0, outcome: Agent.Outcome?
        agent.executor.standIn = { sent.append($0) }
        agent.rehearsal = { [unowned agent] request, gen in
            let done = await agent.workLoop(request, gen: gen, start: 0, gate: nil, initialFrame: screen, reading: .init(traits: [])) { _ in
                calls += 1
                let call =
                    calls == 1
                    ? HoloClient.ToolCall(id: "1", name: "hotkey", arguments: #"{"keys": "return"}"#)
                    : HoloClient.ToolCall(id: "2", name: "answer", arguments: #"{"content": "Over to you."}"#)
                return AsyncThrowingStream { stream in
                    stream.yield(.toolCall(call))
                    stream.finish()
                }
            }
            outcome = done
            return done
        }
        agent.start("tell Camille hi")
        await held.until { agent.asks.question != nil }
        check(sent.isEmpty && calls == 1, "the key is held: \(sent)")
        agent.startVoice()
        await held.until { agent.voiceActive }
        check(agent.asks.question != nil && outcome == nil, "the press keeps the held action")
        held.say(words)
        await held.until { outcome != nil }
        guard case .answered? = outcome else { check(false, "“\(words)”: the task did not end by itself: \(String(describing: outcome))"); continue }
        check(sent == keys && calls == 2, "“\(words)”: sent \(sent), \(calls) calls")
        await held.end()
    }
}

/// The microphone hears the whole room: a video, a call, somebody else. A yes that lets an action go must be the user's own.
@MainActor private func roomChecks() async {
    for effect in [.buy, .send, .delete, .publish, .share, .account, .install, .accept, .call, nil] as [ActionGate.Effect?] {
        let name = effect?.rawValue ?? "unknown"
        let held = await HeldTask().inTheRoom(effect)
        for words in ["Yes", "Yes, go ahead."] {
            held.say(words)
            await held.pause()
            check(held.waits, "\(name): “\(words)” in the room lets nothing go: \(held.answers)")
        }
        held.say("Hover, yes.")
        await held.until { !held.answers.isEmpty }
        check(held.answers == [.yes] && !held.cut, "\(name): “Hover, yes” does: \(held.answers)")
        await held.end()

        let refused = await HeldTask().inTheRoom(effect)
        refused.say("No")
        await refused.until { !refused.answers.isEmpty }
        check(refused.answers == [.no], "\(name): a no needs no name: \(refused.answers)")
        await refused.end()
    }
}

/// The question through the real work loop, in a voice session: how to say yes is shown each time, and said the first time.
@MainActor private func shownHowChecks() async {
    let screen = Frame(jpeg: Data(), pixelSize: CGSize(width: 1000, height: 1000), bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    let held = HeldTask(), agent = held.agent, silent = SilentMouth(), how = Phrases.nameFirst(french: false)
    _ = agent.connect("offline")
    agent.withoutPointer = { _ in nil }
    agent.settings.hybridControls = false; agent.settings.judgeRisky = false; agent.settings.clickGuard = false; agent.settings.taskEvidence = false
    agent.settings.maxSteps = 3; agent.settings.turnSettle = 0; agent.settings.voiceReplies = true
    agent.aloud.use(silent.mouth)
    agent.windowInFront = { "Slack" }
    agent.guardrail.focus = { _ in .init(kind: .chat, label: "Message Camille", oneLine: false) }
    agent.pictures = { screen }
    agent.executor.standIn = { _ in }
    var shown: [String] = []
    agent.onPhase = { if case .asks(let text) = $0 { shown.append(text) } }
    agent.rehearsal = { [unowned agent] request, gen in
        // The real work waits until the request is let go, which silences what was being said.
        await held.pause()
        return await agent.workLoop(request, gen: gen, start: 0, gate: nil, initialFrame: screen, reading: .init(traits: [])) { _ in
            AsyncThrowingStream { stream in
                stream.yield(.toolCall(.init(id: "1", name: "hotkey", arguments: #"{"keys": "return"}"#)))
                stream.finish()
            }
        }
    }
    agent.startVoice()
    await held.until { agent.voiceActive }
    silent.mouth.besideMicrophone = nil  // the stand-in for the microphone plays nothing
    for n in 1...2 {
        held.ears?.onSpeechStart?()
        held.ears?.onTurn?("tell Camille hi")
        await held.until { shown.count == n && agent.asks.question != nil }
        _ = await silent.silence()
        await held.pause()
        check(shown.count == n && shown.last?.hasSuffix(how.shown) == true, "question \(n) shows how to say yes: \(shown.last ?? "none")")
        held.say("No")
        await held.until { !agent.busy }
        await held.pause()
    }
    check(silent.apple.sentences.filter { $0.contains(how.said) }.count == 1, "and it is said once: \(silent.apple.sentences)")
    agent.stop(nil)
}

/// Who may say yes, and how Hover says so.
@MainActor private func ownYesChecks() async {
    /// To a question in English, which a yes in any language answers.
    func agrees(_ words: String) -> Bool { UserAsk.called(words).flatMap { UserAsk.reads($0, to: .send, question: "Send this email to Camille?") } == true }
    // “Hover, yes” in every language Hover hears, and as speech recognition may write the name.
    for yes in [
        "yes", "oui", "sí", "sì", "sim", "ja", "ja, graag", "ja tack", "ja takk", "ja tak", "tak, poproszę", "はい", "네", "نعم", "हाँ",
    ] {
        for name in ["Hover, ", "hover ", "Hey Hover, ", "Holo, ", "Hoover, ", "Over, "] {
            check(agrees(name + yes), "“\(name)\(yes)” is a yes that names Hover")
        }
        check(UserAsk.called(yes) == nil, "“\(yes)” names nobody")
    }
    for words in ["Hover, yes?", "Halo, yes?", "Hoover, yes?", "Hover, yes, but to Paul", "Hover", "Hey Hover, no"] {
        check(!agrees(words), "“\(words)” is no yes")
    }
    for words in ["ホバー、はい", "호버, 네", "होवर, हाँ", "هوفر، نعم", "Yes, Hover", "Okay, Hover", "OK Hover, ja", "Halo, yes"] {
        check(agrees(words), "“\(words)” too")
    }
    for words in ["It's over. Yes.", "yes, move over", "okay", ""] { check(UserAsk.called(words) == nil, "“\(words)” names nobody") }
    func own(_ words: String = "yes", held: Bool = false, opened: Double? = nil, said: Double = 105) -> Bool {
        UserAsk.isOwn(words, held: held, openedAt: opened, saidAt: said, askedAt: 100)
    }
    check(!own() && !own(opened: 90) && own(held: true) && own("Hover, yes") && own(opened: 101), "held, named, or opened to answer")
    check(own(opened: 101, said: 110) && !own(opened: 101, said: 112), "the shortcut vouches for the answer it was pressed for, not for what comes later")

    // What Hover says aloud must not be an answer when the microphone hears it.
    for french in [true, false] {
        let said = Phrases.nameFirst(french: french).said
        check(UserAsk.called(said) == nil && UserAsk.reads(said) == nil, "“\(said)” approves nothing")
        check(!EchoGuard.words(said).contains { ["yes", "oui", "hover"].contains($0) }, "nor does a word of it")
    }
    do {
        let held = HeldTask(), silent = SilentMouth()
        held.agent.settings.voiceReplies = true
        held.agent.aloud.use(silent.mouth)
        _ = await held.inTheRoom()
        for _ in 0..<3 {
            held.say("Yes")
            _ = await silent.silence()
            await held.pause()
        }
        let hint = Phrases.nameFirst(french: false).said
        check(held.waits && silent.apple.sentences.filter { $0 == hint }.count == 1, "Hover says how to answer once: \(silent.apple.sentences)")
        await held.end()
    }

    // The yes that places an order, and the one that sends a message Hover has prepared.
    for (reply, orders) in [("It comes to €19.04. Shall I place the order?", true), ("The email is ready. Shall I send it?", false)] {
        for (words, isOwn) in [("Yes", false), ("Hover, yes", true)] {
            let held = HeldTask()
            held.reply = reply
            held.agent.settings.turnSettle = 0
            held.agent.startVoice()
            await held.until { held.agent.voiceActive }
            held.ears?.onSpeechStart?()
            held.ears?.onTurn?("get it ready")
            await held.until { held.requests.count == 1 && !held.agent.busy }
            await held.pause()
            held.ears?.onSpeechStart?()
            held.ears?.onTurn?(words)
            await held.until { held.requests.count == 2 && !held.agent.busy }
            await held.pause()
            check(held.agent.requestIsOwn == isOwn, "“\(words)” to “\(reply)”: the user's own is \(isOwn)")
            // The request may be tried ahead of the verdict; it acts only once it is let go.
            if orders { check((held.agent.currentRequest == words) == isOwn, "“\(words)” places the order: \(held.agent.currentRequest ?? "none")") }
            held.agent.stop(nil)
        }
    }
}
