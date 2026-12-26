import Foundation

/// The voices of this Mac.
public final class AppleVoices: SpeechEngine, @unchecked Sendable {
    public static let shared = AppleVoices()

    public func voices() async -> [SpeechVoice] { [] }

    public func sound(_ sentence: String, language: String, voice: String?, speed: Double) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish(throwing: SpeechFailure.noVoice(language)) }
    }
}
