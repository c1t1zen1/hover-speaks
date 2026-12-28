import Foundation

/// A voice Hover can speak with.
public struct SpeechVoice: Identifiable, Equatable, Hashable, Sendable {
    /// `apple`: the voices of this Mac. `local`: a voice model on this Mac (`LocalVoices`).
    public enum Engine: String, CaseIterable, Sendable { case apple, local }

    public let engine: Engine
    /// Apple's voice identifier, or `model/voice` for a local one ("phonon-31m/anna").
    public let id: String
    public let name: String
    /// BCP 47 ("en-US", "fr"). A voice that speaks several languages has one entry for each.
    public let language: String
    /// "Premium", "Enhanced", the name of the model… Empty when there is nothing to say.
    public let detail: String

    public init(engine: Engine, id: String, name: String, language: String, detail: String = "") {
        (self.engine, self.id, self.name, self.language, self.detail) = (engine, id, name, language, detail)
    }
}

/// Turns one sentence into sound. The queue, the microphone and the fallback are the `Mouth`'s.
public protocol SpeechEngine: Sendable {
    /// What can be used now, without a download.
    func voices() async -> [SpeechVoice]

    /// 24 kHz mono PCM16 (little endian), each piece as soon as it is there. Ends when the sentence is over, and throws when there is no
    /// sound to give. Cancelling the task that reads it stops the work. `voice` nil, or not one of this engine's: its best for `language`.
    /// `speed`: 1 is normal, 0.5…2.
    func sound(_ sentence: String, language: String, voice: String?, speed: Double) -> AsyncThrowingStream<Data, Error>

    /// The sentence in the pieces to ask for one after the other when Hover begins to speak. More than one only for an engine that gives no
    /// sound before the whole of what it was asked is made.
    func parts(of sentence: String, language: String, voice: String?) -> [String]

    /// Loads what a sentence in this language needs, ahead of it. True: it is ready.
    @discardableResult func prepare(language: String, voice: String?) async -> Bool

    /// Lets go of what it loaded: it is not needed any more.
    func stop()
}

extension SpeechEngine {
    public func parts(of sentence: String, language: String, voice: String?) -> [String] { [sentence] }
    public func prepare(language: String, voice: String?) async -> Bool { true }
    public func stop() {}
}

public enum SpeechFailure: Error, Equatable, CustomStringConvertible {
    /// No voice for this language.
    case noVoice(String)
    /// The engine gave no sound at all.
    case silent
    case engine(String)

    public var description: String {
        switch self {
        case .noVoice(let language): return "No voice for \(language)"
        case .silent: return "The voice made no sound"
        case .engine(let message): return message
        }
    }
}

/// How much Hover says aloud. What it shows does not change.
public enum Talk: String, CaseIterable, Sendable {
    /// Questions and errors.
    case quiet
    /// Also a short answer, and a word when a task is done.
    case normal
    /// Also the whole answer, and a few words on each step.
    case chatty
}
