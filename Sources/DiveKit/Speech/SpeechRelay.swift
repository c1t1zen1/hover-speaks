import Foundation

/// Two ways to the sound of one sentence, read as one. The backup starts when the first way fails, ends with nothing to hear, or has given nothing
/// to hear for `patience` seconds. The way that is heard first is used, and the other one is ended.
enum SpeechRelay {
    /// What comes in while the two work. A way is the first (0) or the backup (1).
    private enum News: Sendable {
        case piece(Data, way: Int)
        case over(Error?, way: Int)
        /// The first way's time is up.
        case late
    }

    /// `used`: once, when sound is first heard. True: the backup spoke. Cancelling the reader ends both ways.
    static func sound(
        _ first: AsyncThrowingStream<Data, Error>, patience: TimeInterval, backup: @escaping @Sendable () -> AsyncThrowingStream<Data, Error>,
        used: @escaping @Sendable (Bool) -> Void
    ) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { stream in
            let relay = Task { await run(first, patience: patience, backup: backup, used: used, into: stream) }
            stream.onTermination = { _ in relay.cancel() }
        }
    }

    private static func run(
        _ first: AsyncThrowingStream<Data, Error>, patience: TimeInterval, backup: @Sendable () -> AsyncThrowingStream<Data, Error>,
        used: @Sendable (Bool) -> Void, into stream: AsyncThrowingStream<Data, Error>.Continuation
    ) async {
        let (news, tell) = AsyncStream.makeStream(of: News.self)
        var readers = [read(first, way: 0, tell)]
        let timer = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, patience) * 1e9))
            if !Task.isCancelled { tell.yield(.late) }
        }
        // However this ends, nothing goes on working.
        defer {
            timer.cancel()
            for reader in readers { reader.cancel() }
        }
        func startBackup() {
            if readers.count == 1 { readers.append(read(backup(), way: 1, tell)) }
        }
        // What each way gave is held back until one of them can be heard: silence is never played from both.
        var held: [[Data]] = [[], []], ears = [SpeechSound(), SpeechSound()]
        var heard: Int?, errors: [Int: Error] = [:], over = 0
        for await item in news {
            guard !Task.isCancelled else { return }
            switch item {
            case .late:
                if heard == nil { startBackup() }
            case .piece(let piece, let way):
                if let heard {
                    if way == heard { stream.yield(piece) }
                    continue
                }
                held[way].append(piece)
                _ = ears[way].add(piece)
                guard ears[way].audible else { continue }
                heard = way
                used(way == 1)
                for (other, reader) in readers.enumerated() where other != way { reader.cancel() }
                for earlier in held[way] { stream.yield(earlier) }
                held = []
            case .over(let error, let way):
                if let heard {
                    if way == heard { return stream.finish(throwing: error) }
                    continue
                }
                errors[way] = error
                over += 1
                startBackup()
                if over == readers.count {
                    // The first way says why, unless it was only silent.
                    let why = errors[0].flatMap { ($0 as? SpeechFailure) == .silent ? nil : $0 } ?? errors[1] ?? SpeechFailure.silent
                    return stream.finish(throwing: why)
                }
            }
        }
    }

    private static func read(_ sound: AsyncThrowingStream<Data, Error>, way: Int, _ tell: AsyncStream<News>.Continuation) -> Task<Void, Never> {
        Task {
            do {
                for try await piece in sound { tell.yield(.piece(piece, way: way)) }
                tell.yield(.over(nil, way: way))
            } catch {
                tell.yield(.over(error, way: way))
            }
        }
    }
}

/// Which way to an Apple voice is asked first. `AVSpeechSynthesizer` as a rule; once two sentences in a row needed the backup, `say` comes first
/// for ten minutes, or until the synthesizer, then the backup, is heard first. One slow sentence is no sign: a large voice takes its time to load.
struct AppleRoute {
    static let lasts: TimeInterval = 600
    private var needed = 0
    private var until: TimeInterval = 0

    /// A sentence was heard. `backup`: from `say`.
    mutating func heard(backup: Bool, at now: TimeInterval) {
        if !backup {
            (needed, until) = (0, 0)
        } else if !startsWithBackup(at: now) {  // while `say` goes first, that it was heard says nothing new about the synthesizer
            needed += 1
            if needed == 2 { (needed, until) = (0, now + Self.lasts) }
        }
    }

    func startsWithBackup(at now: TimeInterval) -> Bool { now < until }
}
