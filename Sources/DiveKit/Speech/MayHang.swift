import Foundation

/// Calls to macOS that may never return. Each has a queue of its own: one that hangs holds up nothing else.
final class MayHang: @unchecked Sendable {
    /// While so many have not returned, no other is made.
    private let most: Int
    private let lock = NSLock()
    private var out = 0

    init(most: Int = 4) { self.most = most }

    static func queue() -> DispatchQueue { DispatchQueue(label: "hover.speech.apple", qos: .userInitiated) }

    /// False: too many have not returned, and `work` is not begun.
    @discardableResult func run(on queue: DispatchQueue = MayHang.queue(), _ work: @escaping @Sendable () -> Void) -> Bool {
        begin(on: queue, work) {}
    }

    /// `done` comes when the call no longer counts as out.
    private func begin<T>(on queue: DispatchQueue, _ work: @escaping @Sendable () -> T, done: @escaping @Sendable (T) -> Void) -> Bool {
        let free = lock.withLock {
            guard out < most else { return false }
            out += 1
            return true
        }
        guard free else { return false }
        queue.async { [self] in
            let answer = work()
            lock.withLock { out -= 1 }
            done(answer)
        }
        return true
    }

    /// What `work` gives. Nil: it did not return within `seconds`, or too many others have not.
    func value<T: Sendable>(within seconds: TimeInterval, _ work: @escaping @Sendable () -> T) async -> T? {
        let (answers, give) = AsyncStream.makeStream(of: T?.self)
        guard begin(on: Self.queue(), work, done: { give.yield($0) }) else { return nil }
        let limit = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            give.yield(nil)
        }
        defer { limit.cancel() }
        for await answer in answers { return answer }
        return nil
    }
}
