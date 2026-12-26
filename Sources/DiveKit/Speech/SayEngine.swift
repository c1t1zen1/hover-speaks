import Foundation

#if canImport(Darwin)
    import Darwin
#else
    import Glibc
#endif

/// Runs `say`, which reads with the voices of this Mac by another way than `AVSpeechSynthesizer`. The sentence goes in on its standard input,
/// never as an argument, and the sound comes out in a file. Both are in a folder of the sentence's own, which is removed however it ends.
final class SayEngine: @unchecked Sendable {
    private let program: URL, folder: URL
    /// No run of `say` takes longer (s).
    private let limit: TimeInterval
    private let lock = NSLock()
    /// The voices `say` knows, once it has told, and those it was asked for in vain.
    private var known: [SayVoice.Listed] = [], sought: Set<String> = []
    private static let prefix = "HoverSpeaks-say-"

    /// A self-test has a program and a folder of its own.
    init(program: URL = URL(fileURLWithPath: "/usr/bin/say"), folder: URL = FileManager.default.temporaryDirectory, limit: TimeInterval = 15) {
        (self.program, self.folder, self.limit) = (program, folder, limit)
    }

    /// One sentence in the voice that stands for this one: 24 kHz mono PCM16. Cancelling the reader ends `say`.
    func sound(_ sentence: String, voice: SpeechVoice, speed: Double) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { stream in
            let work = Task {
                do {
                    for piece in LocalWAV.pieces(try await pcm(sentence, voice: voice, speed: speed)) { stream.yield(piece) }
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
            stream.onTermination = { _ in work.cancel() }
        }
    }

    private func pcm(_ sentence: String, voice: SpeechVoice, speed: Double) async throws -> Data {
        let words = SayVoice.text(sentence)
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SpeechFailure.silent }
        guard let name = SayVoice.pick(name: voice.name, detail: voice.detail, language: voice.language, from: try await voices(for: voice)) else {
            throw SpeechFailure.noVoice(voice.language)
        }
        return try await inFolder { folder in
            // A file and not a pipe: writing to the pipe of a program that has ended would end Hover.
            let input = folder.appendingPathComponent("sentence.txt"), output = folder.appendingPathComponent("sentence.wav")
            try Data(words.utf8).write(to: input)
            let given = try FileHandle(forReadingFrom: input)
            defer { try? given.close() }
            // `say` has the file open: once it runs, nobody else needs it.
            try await run(SayVoice.arguments(voice: name, speed: speed, file: output.path), input: given) { try? FileManager.default.removeItem(at: input) }
            guard let sound = (try? Data(contentsOf: output)).flatMap(LocalWAV.read) else { throw SpeechFailure.silent }
            return LocalWAV.pcm16(LocalWAV.resample(sound.samples, from: sound.rate, to: LocalWAV.rate))
        }
    }

    /// The list is asked for once, and once more for each voice that is not on it: the user may have just installed that one.
    private func voices(for wanted: SpeechVoice) async throws -> [SayVoice.Listed] {
        let (cached, ask) = lock.withLock { () -> ([SayVoice.Listed], Bool) in
            if known.isEmpty { return ([], true) }
            let new = !wanted.name.isEmpty && !SayVoice.lists(name: wanted.name, detail: wanted.detail, language: wanted.language, in: known)
            return (known, new && sought.insert("\(wanted.name) \(wanted.detail) \(wanted.language)").inserted)
        }
        guard ask else { return cached }
        if cached.isEmpty { removeOld() }
        do {
            let listed = try await inFolder { folder in
                let output = folder.appendingPathComponent("voices.txt")
                try Data().write(to: output)
                let taken = try FileHandle(forWritingTo: output)
                defer { try? taken.close() }
                try await run(["-v", "?"], output: taken)
                return SayVoice.list(String(decoding: try Data(contentsOf: output), as: UTF8.self))
            }
            lock.withLock { known = listed }
            return listed
        } catch {
            guard !cached.isEmpty else { throw error }
            return cached
        }
    }

    /// Folders that a Hover which ended in the middle of a sentence left behind. One in use is never a minute old.
    private func removeOld() {
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(Self.prefix) {
            let old = folder.appendingPathComponent(name)
            guard let made = (try? files.attributesOfItem(atPath: old.path))?[.modificationDate] as? Date, made < Date(timeIntervalSinceNow: -60) else {
                continue
            }
            try? files.removeItem(at: old)
        }
    }

    /// A new folder that only the user can open, gone when `work` is over.
    private func inFolder<T>(_ work: (URL) async throws -> T) async throws -> T {
        let new = folder.appendingPathComponent(Self.prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: new) }
        return try await work(new)
    }

    /// Runs `say` to its end. It is ended when the task is cancelled or its time is up. `started`: it runs.
    private func run(
        _ arguments: [String], input: FileHandle = .nullDevice, output: FileHandle = .nullDevice, started: () -> Void = {}
    ) async throws {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        do { try process.run() } catch { throw SpeechFailure.engine("say could not be started") }
        started()
        let deadline = ContinuousClock.now.advanced(by: .seconds(limit))
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                await Self.end(process)
                try Task.checkCancellation()
                throw SpeechFailure.engine("say took too long")
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        guard process.terminationStatus == 0 else { throw SpeechFailure.engine("say failed (status \(process.terminationStatus))") }
    }

    /// Asks it to end, and kills it if it still runs a second later. Returns once it is gone.
    private static func end(_ process: Process) async {
        process.terminate()
        // A task of its own: in the cancelled one, no sleep would wait.
        await Task.detached {
            let patient = ContinuousClock.now.advanced(by: .seconds(1))
            while process.isRunning {
                if ContinuousClock.now >= patient { kill(process.processIdentifier, SIGKILL) }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }.value
    }
}
