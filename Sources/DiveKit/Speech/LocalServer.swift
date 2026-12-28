import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if canImport(Darwin)
    import Darwin
#else
    import Glibc
#endif

/// One audio.cpp server of Hover's own, with one model in it, on a free port of 127.0.0.1. It only ever ends processes it started.
/// `speech` and `prepare` are not for two callers at once (`LocalVoices` queues them); `stop` may come at any moment.
final class LocalServer: @unchecked Sendable {
    private final class Child: @unchecked Sendable {
        let model: String, port: Int, engine: Process
        init(model: String, port: Int, engine: Process) {
            (self.model, self.port, self.engine) = (model, port, engine)
        }
        func end() {
            guard engine.isRunning else { return }
            engine.terminate()
            let engine = engine
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if engine.isRunning { kill(engine.processIdentifier, SIGKILL) }
            }
        }
    }

    private let lock = NSLock()
    private var child: Child?
    /// Raised by `stop`: what began before it gives up.
    private var stops = 0
    private var uses = 0
    private var idleEnd: DispatchWorkItem?
    /// A model that would not load, or died twice, is left alone for a minute, so that another voice can take over without delay.
    private var broken: [String: Date] = [:]
    private let idle: TimeInterval, startLimit: TimeInterval
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // Sentences stay on this Mac, whatever proxy it has.
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HoverSpeaks-voices", isDirectory: true)

    init(idle: TimeInterval = LocalRequest.idle, startLimit: TimeInterval = 90) {
        (self.idle, self.startLimit) = (idle, startLimit)
    }

    var processIdentifier: Int32? { lock.withLock { child?.engine.isRunning == true ? child?.engine.processIdentifier : nil } }

    func stop() {
        let old = lock.withLock {
            stops += 1
            broken = [:]
            idleEnd?.cancel()
            defer { child = nil }
            return child
        }
        old?.end()
    }

    /// Starts the server and loads the model, so that the next sentence does not wait for it.
    func prepare(model: LocalModel, voice: LocalVoice, install: LocalInstall) async throws {
        try await twice(model, voice: voice, install: install) { _ in }
    }

    /// The WAV of one sentence.
    func speech(_ sentence: String, model: LocalModel, voice: LocalVoice, speed: Double, install: LocalInstall) async throws -> Data {
        try await twice(model, voice: voice, install: install) { child in
            try Task.checkCancellation()
            let body = LocalRequest.body(sentence, model: model, voice: voice, speed: speed, models: install.models)
            return try await self.post(body, to: child)
        }
    }

    /// `work` with a running server that has the model. If the server dies, it is started again, once.
    private func twice<T>(_ model: LocalModel, voice: LocalVoice, install: LocalInstall, _ work: (Child) async throws -> T) async throws -> T {
        try await use(model: model) { since in
            var again = false
            while true {
                do {
                    // Loading goes on when this sentence is cancelled: the next one needs the model.
                    let child = try await Task { try await self.started(model, voice: voice, install: install, since: since) }.value
                    return try await work(child)
                } catch is Died {
                    try Task.checkCancellation()
                    guard self.lock.withLock({ self.stops }) == since else { throw CancellationError() }
                    if again {
                        self.lock.withLock { self.broken[model.id] = Date() }
                        throw SpeechFailure.engine("The voice engine stopped twice with \(model.name)")
                    }
                    again = true
                }
            }
        }
    }

    private struct Died: Error {}

    /// Counts the work in progress, and ends the server when there was none for `idle` seconds.
    private func use<T>(model: LocalModel, _ work: (Int) async throws -> T) async throws -> T {
        let since = try lock.withLock {
            if let at = broken[model.id], Date().timeIntervalSince(at) < 60 {
                throw SpeechFailure.engine("The voice engine could not run \(model.name)")
            }
            uses += 1
            idleEnd?.cancel()
            return stops
        }
        defer {
            let end = DispatchWorkItem { [weak self] in self?.endIfIdle() }
            lock.withLock {
                uses -= 1
                if uses == 0 {
                    idleEnd = end
                    DispatchQueue.global().asyncAfter(deadline: .now() + idle, execute: end)
                }
            }
        }
        return try await work(since)
    }

    private func endIfIdle() {
        let old = lock.withLock {
            guard uses == 0 else { return nil as Child? }
            defer { child = nil }
            return child
        }
        old?.end()
    }

    /// The running server if it has this model, else a new one. A new one that dies while loading is `Died`.
    private func started(_ model: LocalModel, voice: LocalVoice, install: LocalInstall, since: Int) async throws -> Child {
        let old = lock.withLock { child }
        if let old, old.model == model.id, old.engine.isRunning { return old }
        lock.withLock { child = nil }
        old?.end()
        // Wait for the old model's memory before the next one is loaded.
        for _ in 0..<60 where old?.engine.isRunning == true { try await Task.sleep(nanoseconds: 50_000_000) }
        let new = try launch(model, install: install, since: since)
        do {
            try await ready(new, since: since)
            // The server may load the model only when first asked, so ask once now.
            let warmUp = LocalRequest.body("Hi.", model: model, voice: voice, speed: 1, models: install.models)
            _ = try await post(warmUp, to: new, limit: startLimit)
        } catch {
            lock.withLock {
                if child === new { child = nil }
                // It cannot load this model: do not make every sentence wait to find that out. A death is tried again first.
                if stops == since, !(error is Died), !(error is CancellationError) { broken[model.id] = Date() }
            }
            new.end()
            throw error
        }
        return new
    }

    private func launch(_ model: LocalModel, install: LocalInstall, since: Int) throws -> Child {
        // Looked at again here: the files may have changed since the voices were listed.
        guard let server = install.server, LocalSafety.safe(server) else { throw SpeechFailure.engine("The voice engine is not installed") }
        let port = try Self.freePort()
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        #if arch(arm64)
            let appleSilicon = true
        #else
            let appleSilicon = false
        #endif
        let configuration = folder.appendingPathComponent("engine-\(port).json")
        let values = LocalRequest.configuration(
            model: model, install: install, port: port, cores: ProcessInfo.processInfo.activeProcessorCount, fastCores: Self.fastCores,
            appleSilicon: appleSilicon)
        try JSONSerialization.data(withJSONObject: values).write(to: configuration)
        let log = folder.appendingPathComponent("engine.log")
        files.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }

        let engine = Process()
        engine.executableURL = server
        engine.arguments = LocalRequest.arguments(configuration: configuration)
        engine.currentDirectoryURL = folder
        // Nothing of Hover's environment is the server's business.
        engine.environment = ["HOME": files.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin", "TMPDIR": folder.path]
        engine.standardInput = FileHandle.nullDevice
        engine.standardOutput = output
        engine.standardError = output

        // A shell that ends the server when its pipe closes, which also happens when Hover crashes or is killed (as MashMouth does).
        let watcher = Process(), pipe = Pipe()
        watcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        watcher.standardInput = pipe
        watcher.standardOutput = FileHandle.nullDevice
        watcher.standardError = FileHandle.nullDevice
        // No other process Hover starts may hold the pipe open: it would outlive Hover.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        engine.terminationHandler = { _ in
            // The watcher goes first: once the server is gone its number may belong to another process.
            if watcher.isRunning { watcher.terminate() }
            try? pipe.fileHandleForWriting.close()
        }
        try engine.run()
        // A server that does not end when asked is killed.
        let script = "cat >/dev/null; kill \"$0\" 2>/dev/null; sleep 3; kill -9 \"$0\" 2>/dev/null"
        watcher.arguments = ["-c", script, String(engine.processIdentifier)]
        do { try watcher.run() } catch {
            engine.terminate()
            throw error
        }
        if !engine.isRunning { watcher.terminate() }
        let new = Child(model: model.id, port: port, engine: engine)
        let stopped = lock.withLock {
            if stops == since { child = new }
            return stops != since
        }
        if stopped {
            new.end()
            throw CancellationError()
        }
        return new
    }

    private func ready(_ new: Child, since: Int) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(new.port)/health")!)
        request.timeoutInterval = 2
        let deadline = Date().addingTimeInterval(startLimit)
        while Date() < deadline {
            guard lock.withLock({ stops }) == since else { throw CancellationError() }
            guard new.engine.isRunning else { throw Died() }
            if let (_, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
                new.engine.isRunning
            {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent("engine-\(new.port).json"))
                return
            }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        throw SpeechFailure.engine("The voice engine took too long to start")
    }

    private func post(_ body: [String: Any], to child: Child, limit: TimeInterval = 60) async throws -> Data {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(child.port)/v1/audio/speech")!)
        request.httpMethod = "POST"
        request.timeoutInterval = limit
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw SpeechFailure.engine("The voice engine could not read this (error \(status))") }
            return data
        } catch let failure as SpeechFailure {
            throw failure
        } catch {
            try Task.checkCancellation()
            // Give a dying process a moment to be gone.
            try? await Task.sleep(nanoseconds: 200_000_000)
            if !child.engine.isRunning { throw Died() }
            // It hangs: the next sentence gets a new one.
            child.end()
            throw SpeechFailure.engine("The voice engine did not answer")
        }
    }

    /// The cores that are not "Efficiency" ones; all of them on a Mac that does not say.
    static let fastCores: Int = {
        let all = ProcessInfo.processInfo.activeProcessorCount
        #if canImport(Darwin)
            func number(_ name: String) -> Int? {
                var value: Int32 = 0, size = MemoryLayout<Int32>.size
                return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
            }
            func text(_ name: String) -> String? {
                var size = 0
                guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
                var value = [CChar](repeating: 0, count: size)
                return sysctlbyname(name, &value, &size, nil, 0) == 0 ? String(cString: value) : nil
            }
            let levels = (0..<(number("hw.nperflevels") ?? 0)).filter { text("hw.perflevel\($0).name") != "Efficiency" }
            let fast = levels.compactMap { number("hw.perflevel\($0).logicalcpu") }.reduce(0, +)
            return fast > 0 ? min(fast, all) : all
        #else
            return all
        #endif
    }()

    private static func freePort() throws -> Int {
        #if canImport(Darwin)
            let handle = socket(AF_INET, SOCK_STREAM, 0)
        #else
            let handle = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        defer { if handle >= 0 { close(handle) } }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let found = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(handle, $0, length) == 0 && getsockname(handle, $0, &length) == 0 }
        }
        guard handle >= 0, found else { throw SpeechFailure.engine("Could not open a local port for the voice engine") }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}
