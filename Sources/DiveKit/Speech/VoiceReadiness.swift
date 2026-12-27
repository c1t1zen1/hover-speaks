import Foundation

/// When the voice model on this Mac is loaded, and how long Hover waits for the first sound of a sentence. A model that still has to load can
/// take many seconds: that is no failure, but nobody wants to hear "Done" half a minute late.
struct VoiceReadiness {
    /// For a voice that is ready, or while the other one can still take over (s).
    var patience: TimeInterval = 4
    /// For Apple's voice: `say` starts beside a synthesizer that gives nothing, and both have to fit (s).
    var applePatience: TimeInterval = 6
    /// For a model that has to load first, when no other voice is left.
    var coldPatience: TimeInterval = 20
    /// The same in the middle of a reply, where the microphone may be closed.
    var midwayPatience: TimeInterval = 8
    /// The server lets go of its model after ten idle minutes (`LocalRequest.idle`): counted a little short.
    static let staysLoaded: TimeInterval = 540
    /// So this often, it is asked for again while the user can speak at any moment.
    static let refresh: TimeInterval = 480

    /// The language the model was loaded for (another one can need another model), and when it last worked.
    private var loaded: (family: String, at: TimeInterval)?
    /// Apple's voice made no sound once: from then on the other one is kept ready.
    private(set) var appleFailed = false
    private var chosen: SpeechVoice.Engine

    init(chosen: SpeechVoice.Engine) { self.chosen = chosen }

    /// The voice on this Mac will be needed, or may be at any moment.
    var wantsLocal: Bool { chosen == .local || appleFailed }

    /// The user's choice now. True: they went back to Apple's voices, and the model can go.
    mutating func choose(_ engine: SpeechVoice.Engine) -> Bool {
        guard engine != chosen else { return false }
        chosen = engine
        guard engine == .apple else { return false }
        (loaded, appleFailed) = (nil, false)
        return true
    }

    mutating func worked(_ engine: SpeechVoice.Engine, language: String, at now: TimeInterval) {
        if engine == .local { loaded = (SpokenText.code(language), now) }
    }

    mutating func failed(_ engine: SpeechVoice.Engine) {
        if engine == .apple { appleFailed = true } else { loaded = nil }
    }

    /// Whether this voice has to load a model before it can speak.
    func isCold(_ engine: SpeechVoice.Engine, language: String, at now: TimeInterval) -> Bool {
        engine == .local && loaded.map { $0.family != SpokenText.code(language) || now - $0.at > Self.staysLoaded } ?? true
    }

    /// How long this voice may take for its first sound. `last`: no other voice is left to try. `text`: the sentence. The model on this Mac gives
    /// it as a whole, so a long one takes longer, and a Mac that is busy with something else adds to it.
    func limit(_ engine: SpeechVoice.Engine, language: String, last: Bool, midway: Bool, at now: TimeInterval, text: String = "") -> TimeInterval {
        let isCold = isCold(engine, language: language, at: now)
        if last, isCold { return midway ? min(midwayPatience, coldPatience) : coldPatience }
        guard engine == .local else { return applePatience }
        // Up to 9 s for 90 characters: the other voice still has time before the sentence is old (`isWorthSaying`).
        return isCold ? patience : patience * min(2.25, max(1, 1 + 0.02 * Double(text.count - 28)))
    }

    /// How long after it happened a sentence is still worth hearing. What waits for the user's answer always is.
    static func isWorthSaying(_ line: SpeechLine.Line, at now: TimeInterval) -> Bool {
        guard !line.waits else { return true }
        let limit: TimeInterval =
            switch line.kind {
            case .step: 3
            case .done: 6
            case .question, .error, .answer, .aside: 12
            }
        return now - line.since <= limit
    }
}
