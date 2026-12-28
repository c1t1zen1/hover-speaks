import Foundation

/// Voice models on this Mac, those MashMouth downloaded.
public final class LocalVoices: SpeechEngine, @unchecked Sendable {
    public static let shared = LocalVoices()

    private let install: @Sendable () -> LocalInstall
    private let server: LocalServer
    private let queue = Queue()
    private let lock = NSLock()
    /// Seconds of speech made per second, of each model's first sentence of a second or more.
    private var speeds: [String: Double] = [:]

    public convenience init() { self.init(install: { LocalInstall.find() }, server: LocalServer()) }

    init(install: @escaping @Sendable () -> LocalInstall, server: LocalServer) {
        (self.install, self.server) = (install, server)
    }

    public func voices() async -> [SpeechVoice] {
        LocalChoice.list(install().ready, slow: lock.withLock { Set(speeds.filter { $0.value < 1 }.keys) })
    }

    /// Loads the model of this voice ahead of the first sentence. Nothing happens without one; a failure shows when Hover speaks.
    @discardableResult public func prepare(language: String, voice: String? = nil) async -> Bool {
        let done = Flag()
        await queue.add { [self] in
            let found = install()
            guard !Task.isCancelled, let choice = LocalChoice.voice(voice, language: language, ready: found.ready) else { return }
            if (try? await server.prepare(model: choice.model, voice: choice.voice, install: found)) != nil { done.isUp = true }
        }.value
        return done.isUp
    }

    /// A small model makes the rest of a sentence in less time than its beginning lasts. A large one would leave a gap.
    public func parts(of sentence: String, language: String, voice: String?) -> [String] {
        guard LocalChoice.voice(voice, language: language, ready: install().ready)?.model.small == true else { return [sentence] }
        return SentenceFeed.opening(sentence)
    }

    /// Raised in the queue, read once it is over.
    private final class Flag: @unchecked Sendable { var isUp = false }

    public func sound(_ sentence: String, language: String, voice: String?, speed: Double) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { stream in
            let asked = Task {
                let turn = await queue.add { [self] in
                    do {
                        try Task.checkCancellation()
                        for piece in LocalWAV.pieces(try await pcm(sentence, language: language, voice: voice, speed: speed)) {
                            stream.yield(piece)
                        }
                        stream.finish()
                    } catch {
                        stream.finish(throwing: error)
                    }
                }
                await withTaskCancellationHandler {
                    await turn.value
                } onCancel: {
                    turn.cancel()
                }
            }
            stream.onTermination = { _ in asked.cancel() }
        }
    }

    /// Ends the voice server, if one runs: Hover quits, or another engine was chosen.
    public func stop() { server.stop() }

    private func pcm(_ sentence: String, language: String, voice: String?, speed: Double) async throws -> Data {
        let found = install()
        guard let choice = LocalChoice.voice(voice, language: language, ready: found.ready) else { throw SpeechFailure.noVoice(language) }
        guard !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SpeechFailure.silent }
        // Load first, so that the time measured is the sentence's alone.
        try await server.prepare(model: choice.model, voice: choice.voice, install: found)
        try Task.checkCancellation()
        let asked = Date()
        let wav = try await server.speech(sentence, model: choice.model, voice: choice.voice, speed: speed, install: found)
        let took = max(Date().timeIntervalSince(asked), 0.001)
        guard let sound = LocalWAV.read(wav) else { throw SpeechFailure.silent }
        measured(choice.model.id, seconds: Double(sound.samples.count) / Double(sound.rate), took: took)
        return LocalWAV.pcm16(LocalWAV.resample(sound.samples, from: sound.rate, to: LocalWAV.rate))
    }

    /// Numbers only: never the words.
    private func measured(_ model: String, seconds: Double, took: Double) {
        let first = lock.withLock {
            guard speeds[model] == nil, seconds >= 1 else { return false }
            speeds[model] = seconds / took
            return true
        }
        if first { NSLog("%@", String(format: "Local voice \(model): %.2f s to sound, %.1f times real time", took, seconds / took)) }
    }

    /// One piece of work at a time, in the order it came: the server holds one model.
    private actor Queue {
        private var last: Task<Void, Never>?

        func add(_ work: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
            let before = last
            let next = Task {
                await before?.value
                await work()
            }
            last = next
            return next
        }
    }
}
