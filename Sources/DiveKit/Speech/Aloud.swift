import AppKit

/// What Hover says of a task, and when: between the `Agent`, which knows what happens, and the `Mouth`, which speaks. How much is said is the
/// user's choice (`Talk`); everything is on the screen anyway.
@MainActor final class Aloud {
    /// Only the app speaks: a self-test or a bench makes no sound, and loads no voice.
    var allowed = false
    private(set) var mouth: Mouth
    private weak var agent: Agent?
    /// An answer being written. The user can silence it.
    private struct Writing {
        var answer: AnswerAloud
        var silenced = false
        /// No voice was ready for its beginning.
        var tooLate = false
    }
    private var writing: [SpokenText.Kind: Writing] = [:]
    /// The last question, to ask it again: once, for a yes that came before its end.
    private var question: (sentences: [String], language: String, kind: SpokenText.Kind)?
    /// Hover's voice begins (true) or is over: for the microphone.
    var onSpeaking: ((Bool) -> Void)?
    /// Watches for Esc while Hover speaks, also when no task runs.
    private var keys: [Any] = []
    private var ready: Task<Void, Never>?
    private var silencedAt: TimeInterval?
    private var stepOver: TimeInterval = 0
    /// The user is talking.
    private(set) var hearsUser = false
    /// Times Hover heard itself although it can be talked over: twice, and the echo test counts no more.
    private var echoes = 0

    init(for agent: Agent) {
        self.agent = agent
        mouth = Self.realMouth()
        listen()
    }

    private static func realMouth() -> Mouth {
        Mouth(
            voices: .real, loudspeaker: SpeechPlayer(),
            echo: EchoGuard(always: { LocalIntent.isStop($0) || UserAsk.reads($0) == false }, agrees: { Self.agrees($0) }))
    }

    /// Words that can say yes to something, in any language Hover knows.
    private static func agrees(_ words: String) -> Bool {
        !PlainYes.languages(words).isEmpty || [nil, .send, .delete, .publish].contains { UserAsk.reads(words, to: $0) == true }
    }

    /// A self-test's mouth.
    func use(_ mouth: Mouth) {
        self.mouth = mouth
        allowed = true
        listen()
    }

    private func listen() {
        mouth.onSpeaking = { [weak self] on in
            self?.watchKeys(on)
            self?.onSpeaking?(on)
        }
        mouth.onTooLate = { [weak self] in
            guard let self else { return }
            for kind in self.writing.keys { self.writing[kind]?.tooLate = true }
        }
        mouth.onLog = { [weak self] event, details in self?.agent?.log?.event(event, details) }
    }

    private var isOn: Bool { allowed && agent?.settings.voiceReplies == true }

    // MARK: the languages

    private var english: Locale { agent?.englishVoice ?? Ears.preferredLocale() }

    /// The voice for a text. "OK" or a name says nothing: then the language of the request.
    private func language(_ text: String) -> String {
        let words = SpokenLanguage.of(text) == nil ? agent?.currentRequest ?? text : text
        return Self.tag(SpokenLanguage.voice(for: words, english: english))
    }

    private static func tag(_ locale: Locale) -> String { locale.identifier.replacingOccurrences(of: "_", with: "-") }

    // MARK: what is said

    /// What the user is told of the task.
    func tell(_ phase: Agent.Phase) {
        guard isOn else { return }
        switch phase {
        case .finished(let text): finish(text)
        case .completed:
            if writing.removeValue(forKey: .answer) == nil, SpokenText.says(.done, at: Preferences.talk) {
                speak([SpokenText.done(language(""))], .done, language(""))
            }
            mouth.expects(more: false)
        case .failed(let why):
            writing = [:]
            // A stop is the user's own doing.
            if !["Stopped", InputDriver.interrupted].contains(why) { say(Phrases.shown(why), as: .error) }
            mouth.expects(more: false)
        case .caption(let caption): step(caption)
        default: break
        }
    }

    /// The answer so far, where it is already shown: its first sentence is said at once.
    func write(_ text: String, as kind: SpokenText.Kind = .answer) {
        guard isOn else { return }
        var current = writing[kind] ?? fresh()
        guard !current.silenced, !current.tooLate else { return }
        let sentences = current.answer.write(text)
        writing[kind] = current
        guard !sentences.isEmpty else { return }
        speak(sentences, kind, current.answer.language)
        mouth.expects(more: true)
    }

    /// The whole answer: what was not said yet, as far as the user wants to hear it.
    func finish(_ text: String, as kind: SpokenText.Kind = .answer) {
        guard isOn else { return }
        var current = writing.removeValue(forKey: kind) ?? fresh()
        guard !current.silenced else { return }
        let asks = ReplyPolicy.asksBack(text)
        // Its beginning was not heard: only a question is still worth it.
        if current.tooLate { current = fresh(.quiet) }
        let sentences = current.answer.end(text, asks: asks, order: asks && !OrderGate.amounts(text).isEmpty)
        speak(sentences, kind, current.answer.language, waits: asks)
        if asks { question = (sentences, current.answer.language, kind) }
        mouth.expects(more: false)
    }

    private func fresh(_ talk: Talk = Preferences.talk) -> Writing {
        Writing(answer: AnswerAloud(talk: talk) { [weak self] in self?.language($0) ?? "en-US" })
    }

    /// The answer will not come.
    func drop(_ kind: SpokenText.Kind) {
        if writing.removeValue(forKey: kind) != nil { mouth.expects(more: false) }
    }

    /// A sentence of Hover's own. `french`: the language it is in, when it is known.
    func say(_ text: String, as kind: SpokenText.Kind, french: Bool? = nil) {
        guard isOn else { return }
        let language = french.map { $0 ? "fr-FR" : Self.tag(english) } ?? language(text)
        let sentences = SpokenText.lines(text, as: kind, talk: Preferences.talk, language: language)
        speak(sentences, kind, language)
        if kind == .question { question = (sentences, language, kind) }
    }

    /// While the microphone is closed for it, a word on a step now and then is enough: the user must be able to say "stop".
    private func step(_ caption: String) {
        guard SpokenText.says(.step, at: Preferences.talk), let words = SpokenText.step(caption, french: Phrases.french) else { return }
        guard agent?.speechDeafens != true || ProcessInfo.processInfo.systemUptime - stepOver > 3 else { return }
        speak([words], .step, Phrases.french ? "fr-FR" : Self.tag(english))
    }

    private func speak(_ sentences: [String], _ kind: SpokenText.Kind, _ language: String, waits: Bool = false) {
        guard isOn, !sentences.isEmpty else { return }
        mouth.say(sentences, language: language, as: kind, waits: waits)
    }

    /// The question once more. Not a second time: whatever answers it may be Hover's own voice.
    func askAgain() {
        userTalks(false)
        // It is still to be read: once is enough.
        guard let asked = question, mouth.speaking || !mouth.saying(asked.kind) else { return }
        question = nil
        speak(asked.sentences, asked.kind, asked.language, waits: true)
    }

    // MARK: the voice model on this Mac

    /// A task starts, or the microphone opens: Hover will speak soon. `request`: tells the language.
    func getReady(for request: String? = nil) {
        guard isOn else { return }
        mouth.prepare(language: request.map(language) ?? Self.tag(english))
    }

    /// While the microphone is on, the user can speak at any moment: the model stays loaded. Not when it is off.
    func staysReady(_ on: Bool) {
        ready?.cancel()
        ready = nil
        guard on, allowed else { return }
        ready = Task { [weak self] in
            while !Task.isCancelled {
                self?.getReady()
                try? await Task.sleep(nanoseconds: UInt64(VoiceReadiness.refresh * 1e9))
            }
        }
    }

    // MARK: silence

    /// Silence, now, and nothing left to say: a stop, or a new request.
    func stop() {
        writing = [:]
        question = nil
        mouth.stop()
    }

    /// The next request begins, and the user did not say it over Hover's voice: the end of the last task is still told, or a "Done" on its way
    /// would never be heard when one request follows another. Not while the user talks: it would start over their words.
    func handOver() {
        guard !hearsUser else { return taken() }
        writing = [:]
        question = nil
        mouth.handOver()
        userTalks(false)
    }

    /// The user's words were taken, and nothing waits for them any more.
    func taken() {
        stop()
        userTalks(false)
    }

    /// The question was answered while it was read.
    func answered() {
        question = nil
        if mouth.busy, mouth.saying(.question) { mouth.stop() }
    }

    /// Esc silences Hover while it speaks. What it was saying stays unsaid, the task goes on. True: this key press did, whoever asks.
    func silences(at time: TimeInterval) -> Bool {
        if silencedAt == time { return true }
        guard mouth.speaking else { return false }
        silencedAt = time
        for kind in writing.keys { writing[kind]?.silenced = true }
        mouth.stop()
        return true
    }

    private func watchKeys(_ on: Bool) {
        if !on, mouth.said == [.step] { stepOver = ProcessInfo.processInfo.systemUptime }
        keys.forEach(NSEvent.removeMonitor)
        keys = []
        guard on else { return }
        let pressed: (NSEvent) -> Void = { [weak self] event in
            if event.keyCode == 53 { MainActor.assumeIsolated { _ = self?.silences(at: event.timestamp) } }
        }
        keys = [
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: pressed),
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
                pressed($0)
                return $0
            },
        ].compactMap { $0 }
    }

    // MARK: the microphone

    /// The user began to talk (true): Hover stops, and says nothing new until they are done. Words that were for someone else let it go on.
    func userTalks(_ on: Bool) {
        hearsUser = on
        if on, mouth.speaking { mouth.stop() }
        mouth.hold(on)
    }

    /// Whether these words, heard at that time, were Hover's own.
    func isEcho(_ words: String, _ time: ClosedRange<TimeInterval>?) -> Bool {
        guard let time else { return false }
        let voice = mouth.echo.voice(words, from: time.lowerBound, until: time.upperBound)
        if voice == .hover, agent?.speechDeafens == false {
            echoes += 1
            if echoes == 2 { EchoTest.forget() }
        }
        return voice != .user
    }
}

extension Agent {
    /// Esc, as any part of the app sees it: true when it only silenced Hover, and does nothing else.
    public func silences(_ event: NSEvent) -> Bool { aloud.silences(at: event.timestamp) }

    /// How far a mouth is open for what Hover says now, 0…1. Nil: it says nothing.
    public var lips: Float? { aloud.allowed ? mouth.open : nil }

    /// The user chose another voice: the model of the one they left is let go.
    public func voiceChanged() { if aloud.allowed { mouth.voiceChanged() } }

    /// Whether Hover may speak at all. Only the app sets it.
    public var speaksAloud: Bool {
        get { aloud.allowed }
        set { aloud.allowed = newValue }
    }
}

extension SpeechVoice.Engine {
    var voices: SpeechEngine {
        switch self {
        case .apple: return AppleVoices.shared
        case .local: return LocalVoices.shared
        }
    }
}

extension Mouth.Voices {
    /// The voices of this Mac, those the user chose.
    static var real: Self {
        .init(
            chosen: { Preferences.voiceEngine }, engine: { $0.voices },
            voice: { Preferences.voice($0, language: $1) }, speed: { Preferences.speechSpeed })
    }
}
