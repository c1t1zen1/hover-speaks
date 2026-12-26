import Foundation

/// Voice models on this Mac, those MashMouth downloaded.
public final class LocalVoices: SpeechEngine, @unchecked Sendable {
    public static let shared = LocalVoices()

    public func voices() async -> [SpeechVoice] { [] }

    public func sound(_ sentence: String, language: String, voice: String?, speed: Double) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish(throwing: SpeechFailure.noVoice(language)) }
    }

    /// Ends the voice server, if one runs: Hover quits, or another engine was chosen.
    public func stop() {}
}
