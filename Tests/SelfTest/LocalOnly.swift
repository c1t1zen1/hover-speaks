import Foundation
@testable import DiveKit

/// The user's own server: Hover never calls H, and with a server on this Mac nothing Hover sends leaves it.
@MainActor func localOnlyChecks() async {
    for (typed, expected) in [
        ("localhost:1234", "http://localhost:1234/v1"), ("http://0.0.0.0:8000/v1/", "http://127.0.0.1:8000/v1"),
        (" http://127.0.0.1:8080/v1/chat/completions ", "http://127.0.0.1:8080/v1"), ("https://gpu.example.com/llm/v1", "https://gpu.example.com/llm/v1"),
        ("", nil), ("my server", nil), ("ftp://localhost/v1", nil), ("http://me:secret@localhost/v1", nil), ("https://api.hcompany.ai/v1", nil),
        ("api.eu.hcompany.ai", nil),
    ] as [(String, String?)] {
        let url = OwnServer.address(typed)?.absoluteString
        check(url == expected, "“\(typed)” is \(url ?? "no address")")
    }
    for (address, here) in [
        ("http://127.0.0.1:8000/v1", true), ("http://127.8.9.1/v1", true), ("http://localhost:1/v1", true),
        ("http://LOCALHOST/v1", true), ("http://[::1]:8000/v1", true),
        ("http://127.0.0.1.example.com/v1", false), ("http://localhost.example.com/v1", false), ("http://192.168.1.20/v1", false),
        ("http://mac.local/v1", false), ("http://128.0.0.1/v1", false), ("http://[fe80::1]/v1", false),
    ] { check(LocalOnly.isLoopback(URL(string: address)!) == here, "\(address) \(here ? "is" : "is not") this Mac") }
    everyConnectionAsks()

    guard !HoloClient.isSelfHosted else { return }
    check(!LocalOnly.on && LocalOnly.allows(URL(string: HoloClient.defaultBaseURL)), "with H, everything works as before")
    let saved = (Preferences.model, Preferences.speechEngine, Preferences.baseURL, Preferences.modelSource, Preferences.fallbackToH)
    let facts = Preferences.serverFacts
    URLProtocol.registerClass(SimulatedServer.self)  // for the calls of the shared session
    defer {
        URLProtocol.unregisterClass(SimulatedServer.self)
        SimulatedServer.status = nil
        OwnServer.leave()
        check(!HoloClient.isSelfHosted && !LocalOnly.on, "back to H")
        (Preferences.model, Preferences.speechEngine, Preferences.baseURL, Preferences.modelSource, Preferences.fallbackToH) = saved
        Preferences.serverFacts = facts
    }
    Preferences.fallbackToH = false
    /// A client of the server in the settings now.
    func client() -> HoloClient { HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self]) }
    let onH = client()
    func said(_ model: String) async -> String {
        do {
            let client = client()
            let pool = ModelPool.standard(primary: model, fallback: "holo4-27b")
            for try await event in HedgedCall.stream(client: client, pool: pool, messages: [.user("Hello")], tools: [], options: .init()) {
                if case .fellBack = event { check(false, "never falls back to H") }
            }
            return "answered"
        } catch { return Agent.describe(error) }
    }
    for (server, host) in [("http://127.0.0.1:8000/v1", "127.0.0.1"), ("https://gpu.example.com/v1", "gpu.example.com")] {
        // A model of H's by name, too: it is the user's server that has it.
        for model in ["my-model", HoloModels.main] {
            check(OwnServer.use(URL(string: server)!, key: "", model: model) && Preferences.model == model, "the server and its model are kept")
            for (status, expected) in [
                (nil, "did not answer"), (503, "had an error (503)"), (404, "does not have this model"), (401, "refused the key"), (200, "answered"),
            ] as [(Int?, String)] {
                SimulatedServer.status = status
                _ = SimulatedServer.asked()
                // Twice: a server that failed is asked again, not replaced.
                let first = await said(model), second = await said(model)
                let asked = SimulatedServer.asked()
                check(first.contains(expected) && first == second, "\(host), \(status ?? 0): “\(first)”")
                check(asked == [host, host], "\(host), \(status ?? 0): only the user's server is asked: \(asked)")
                check(status == 200 || Phrases.inFrench(first) != first, "said in French too: \(first)")
            }
            SimulatedServer.status = 200
            await HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self]).warmUp()
            _ = try? await Decide.yes("Ready?", client: client())
            _ = await HServer.choose(key: "hk-test")
            let around = Set(SimulatedServer.asked())
            check(around == [host], "nor is H for the warm-up, a judgment or its choice of server: \(around)")
        }
    }

    OwnServer.use(URL(string: "http://127.0.0.1:8000/v1")!, key: "", model: "my-model")
    check(LocalOnly.on && !LocalOnly.allows(URL(string: "https://api.elevenlabs.io")) && !LocalOnly.allows(nil), "a server on this Mac closes the rest")
    let here = client()
    check(
        here.server.timeout == Preferences.ownServerTimeout && here.localSession.configuration.timeoutIntervalForRequest == here.server.timeout
            && here.server.timeout >= 300, "a server on this Mac gets its minutes: \(here.server.timeout)")
    check(
        !here.server.allows(URL(string: HoloClient.defaultBaseURL)) && onH.server.allows(URL(string: HoloClient.defaultBaseURL)),
        "a task begun on H finishes there, a new one stays here")
    Preferences.fallbackToH = true
    check(!LocalOnly.on && client().server.allows(URL(string: HoloClient.defaultBaseURL)), "not when the user lets H stand in")
    Preferences.fallbackToH = false
    _ = SimulatedServer.asked()
    for item in Vault.items { if case .unreachable = await Vault.check(item.id, value: "k") {} else { check(false, "\(item.title) is not asked") } }
    await client().ramp(HoloClient.hEndpoint)
    await onH.ramp(HoloClient.hEndpoint)
    check(SimulatedServer.asked().isEmpty, "no key is checked, nothing warms up")
    for engine in ["elevenlabs", "gradium", nil] as [String?] {
        Preferences.speechEngine = engine
        check(CloudSpeech.engine == "local" && CloudSpeech.session() == nil && !CloudSpeech.available, "\(engine ?? "default") voice: on this Mac")
    }
    check(ScribeSession(auth: .key("k")).isDead && GradiumSession(key: "k").isDead, "a cloud voice does not even connect")
    UserDefaults.standard.register(defaults: ["whisperURL": "https://gpu.example.com/v1"])
    Preferences.speechEngine = "whisper-gpu"
    check(WhisperGPU.remote == nil, "nor a Whisper that runs elsewhere")
    UserDefaults.standard.register(defaults: ["whisperURL": "http://127.0.0.1:18004/v1"])
    check(WhisperGPU.remote != nil, "a Whisper on this Mac stays")
    for (what, call) in [
        ("an address", { _ = try await WebFetch.get("https://example.com") }), ("the sign-in", { try await HSignIn.connect {} }),
    ] as [(String, () async throws -> Void)] {
        do { try await call(); check(false, "\(what) is refused") } catch { check(error is LocalOnly.Refused, "\(what) is refused: \(error)") }
    }
    #if os(Windows)
        do { _ = try await Release.fetch(Release.feed, most: 1, asked: false); check(false, "an update is refused") } catch {
            check(error is LocalOnly.Refused, "an update is refused: \(error)")
        }
    #endif
    check(SimulatedServer.asked().isEmpty, "nothing was asked")
}

/// Any file that can open a connection asks `LocalOnly`, or is listed here with why it need not.
private func everyConnectionAsks() {
    let exempt = [
        "ParakeetDownload.swift": "a download the user starts",
        "HServer.swift": "refuses while Hover is not on H",
        "ServerCheck.swift": "a test of the address the user typed, with a picture made for it",
        "LocalServer.swift": "the voice engine of the user, on this Mac", "SayEngine.swift": "runs say",
        "SignInCallback.swift": "listens on this Mac, for the sign-in",
        "Permissions.swift": "runs tccutil", "UninstallHover.swift": "runs tccutil", "SetupModel.swift": "opens Hover again",
        "ToolSandbox.swift": "a sandbox without network", "AppScript.swift": "drives an app of the user's",
    ]
    let root = URL(fileURLWithPath: #filePath).absoluteURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var found = 0
    for folder in ["Sources/DiveKit", "Sources/Hover"] {
        for case let file as URL in FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)!
        where file.pathExtension == "swift" {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                text.range(of: #"URLSession\b|\bNW[A-Z]\w+\(|\bProcess\(\)|SPUStandardUpdaterController\(|\bCFStream|\bsocket\("#, options: .regularExpression)
                    != nil
            else { continue }
            found += 1
            check(text.contains("LocalOnly.") || exempt[file.lastPathComponent] != nil, "\(file.lastPathComponent) goes online without asking LocalOnly")
        }
    }
    check(found > 10, "the sources were read: \(found)")
}
