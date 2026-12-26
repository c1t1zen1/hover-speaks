import Foundation

/// One sentence in a voice, from the settings page. Another preview, or `stop`, ends it.
@MainActor public enum SpeechPreview {
    public static func play(_ voice: SpeechVoice, speed: Double) async throws { throw SpeechFailure.silent }
    public static func stop() {}
}
