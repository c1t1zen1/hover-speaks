import Foundation

/// One sentence in a voice, from the settings page. Another preview, or `stop`, ends it.
@MainActor public enum SpeechPreview {
    private static let loudspeaker = SpeechPlayer()
    private static var current: Mouth?

    /// Returns when the sentence is over, or was stopped. Throws `SpeechFailure` when this voice makes no sound: no other takes its place here.
    public static func play(_ voice: SpeechVoice, speed: Double) async throws {
        stop()
        // The user waits for it: a voice model gets the time it takes to load, Apple's the time to try both its ways.
        let patience: TimeInterval = voice.engine == .local ? 30 : 8
        let mouth = Mouth(
            voices: .init(chosen: { voice.engine }, engine: { _ in voice.engine.voices }, voice: { _, _ in voice.id }, speed: { speed }),
            loudspeaker: loudspeaker,
            echo: EchoGuard(always: { _ in false }, agrees: { _ in false }), patience: patience, applePatience: patience)
        var spoke = false, failure: String?
        mouth.onSpeaking = { spoke = spoke || $0 }
        mouth.onLog = { _, details in failure = details["error"] as? String ?? failure }
        current = mouth
        VoiceIO.hushed = true
        mouth.say([sentence(voice.language)], language: voice.language, as: .question)
        while mouth.busy, !Task.isCancelled { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard current === mouth else { return }  // another preview, or a stop
        stop()
        guard spoke || Task.isCancelled else { throw failure.map(SpeechFailure.engine) ?? .silent }
    }

    public static func stop() {
        current?.stop()
        current = nil
        VoiceIO.hushed = false
    }

    nonisolated static func sentence(_ language: String) -> String { sentences[SpokenText.code(language)] ?? sentences["en"]! }

    private nonisolated static let sentences = [
        "en": "Hi, I’m Hover. This is how I sound.", "fr": "Bonjour, je suis Hover. Voici ma voix.", "de": "Hallo, ich bin Hover. So klinge ich.",
        "es": "Hola, soy Hover. Así sueno.", "it": "Ciao, sono Hover. Questa è la mia voce.", "pt": "Olá, sou o Hover. Esta é a minha voz.",
        "nl": "Hallo, ik ben Hover. Zo klink ik.", "pl": "Cześć, jestem Hover. Tak brzmię.", "sv": "Hej, jag är Hover. Så här låter jag.",
        "no": "Hei, jeg er Hover. Slik høres jeg ut.", "fi": "Hei, olen Hover. Tältä kuulostan.", "ja": "こんにちは、Hoverです。こんな声で話します。",
        "ko": "안녕하세요, 저는 Hover예요. 제 목소리는 이렇습니다.", "ar": "مرحبًا، أنا هوفر. هكذا يبدو صوتي.", "hi": "नमस्ते, मैं Hover हूँ। मेरी आवाज़ ऐसी है।",
    ]
}
