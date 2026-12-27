import Foundation
@testable import DiveKit

/// Stands in for every server: notes the request, then answers `status`, or fails like a lost connection. Nothing leaves this Mac.
final class SimulatedServer: URLProtocol {
    nonisolated(unsafe) static var status: Int?
    /// Another answer from H's European server: a status, or 0 for a lost connection.
    nonisolated(unsafe) static var europe: Int?
    nonisolated(unsafe) private static var hosts: [String] = []
    /// The probability of each first token, by model; any other model needs credits (402).
    nonisolated(unsafe) static var tokens: [String: [String: Double]]?
    /// A server without token probabilities: it answers every request with this word.
    nonisolated(unsafe) static var word: String?
    /// The stream a host answers with, by host; it then needs no `status`.
    nonisolated(unsafe) static var streams: [String: String] = [:]
    nonisolated(unsafe) private static var bearers: Set<String> = []
    /// What went in the Authorization header since the last call, with the host.
    static func sent() -> Set<String> {
        lock.withLock {
            defer { bearers = [] }
            return bearers
        }
    }
    private static let lock = NSLock()
    private static func model(_ request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        return ((try? JSONSerialization.jsonObject(with: stream)) as? [String: Any])?["model"] as? String ?? ""
    }
    /// The servers asked since the last call.
    static func asked() -> [String] {
        lock.withLock {
            defer { hosts = [] }
            return hosts
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.withLock {
            Self.hosts.append(request.url!.host!)
            if let bearer = request.value(forHTTPHeaderField: "Authorization") { Self.bearers.insert(request.url!.host! + " " + bearer) }
        }
        if let stream = Self.streams[request.url!.host!] {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(stream.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let word = Self.word {
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"choices":[{"message":{"content":"\#(word)"}}]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if let tokens = Self.tokens {
            let p = tokens[Self.model(request)]
            let tops = (p ?? [:]).map { #"{"token":"\#($0.key)","logprob":\#(log($0.value))}"# }.joined(separator: ",")
            let response = HTTPURLResponse(url: request.url!, statusCode: p == nil ? 402 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(#"{"choices":[{"logprobs":{"content":[{"top_logprobs":[\#(tops)]}]}}]}"#.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let special = request.url!.host! == "api.eu.hcompany.ai" ? Self.europe : nil
        guard let status = special ?? Self.status, status != 0 else { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"error":{"message":"simulated"}}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// A yes to the total of an order counts only once a model says that it is for Hover, or when it names Hover.
@MainActor private func spokenYesChecks(_ client: HoloClient) async {
    defer { SimulatedServer.tokens = nil; _ = SimulatedServer.asked() }
    let spare = "holo4-35b-a3b"
    for (words, models, expected, calls) in [
        ("Yes", [HoloModels.main: 0.9], true, 1), ("Yes", [HoloModels.main: 0.45], false, 1), ("Yes", [spare: 0.9], true, 3), ("Yes", [spare: 0.1], false, 3),
        ("Yes", [:], false, 3), ("Hover, yes", [:], true, 0), ("Oui Hover", [:], true, 0),
    ] as [(String, [String: Double], Bool, Int)] {
        SimulatedServer.tokens = models.mapValues { ["Yes": $0, "No": 1 - $0] }
        _ = SimulatedServer.asked()
        let pool = ModelPool(HoloModels.hosted, limit: 10)
        let meant = await UserAsk.isMeant(words, question: "Place the order?", app: nil, threshold: 0.2, client: client, pool: pool).yes
        let asked = SimulatedServer.asked().count
        check(meant == expected && asked == calls, "“\(words)” with \(models): \(meant), \(asked) calls")
    }
    // Words that are no plain yes or no: Holo reads them, and only a clear yes is one.
    for (p, expected) in [(["A": 0.95, "C": 0.05], true), (["A": 0.8, "C": 0.2], nil), (["B": 0.7, "C": 0.3], false), (["C": 0.9, "A": 0.1], nil)]
        as [([String: Double], Bool?)]
    {
        for model in [HoloModels.main, spare] {
            SimulatedServer.tokens = [model: p]
            let pool = ModelPool(HoloModels.hosted, limit: 10)
            let answer = await UserAsk.understood("that one is fine by me", question: "Send this email?", client: client, pool: pool)
            check(answer == expected, "\(p) from \(model): \(String(describing: answer))")
        }
    }
    SimulatedServer.tokens = [:]
    let nobody = await UserAsk.understood("fine by me", question: "Send?", client: client, pool: ModelPool(HoloModels.hosted, limit: 10))
    check(nobody == nil, "no model answers: no yes")
}

/// Everything goes to the H server that took the key, whatever earlier versions saved. When Europe fails, the US answers; when the US fails, Hover says so.
@MainActor func serverChecks() async {
    let european = "https://api.eu.hcompany.ai/v1", local = "http://127.0.0.1:8000/v1"
    check(
        [european, european + "/", "https://API.EU.hcompany.ai/v1", "https://api.hcompany.ai/v1", "", nil].allSatisfy {
            HoloClient.server($0).absoluteString == HoloClient.defaultBaseURL
        }
            && HoloModels.url(european) == nil, "a saved server of H is ignored: the key decides")
    await serverChoiceChecks()
    check(HoloClient.server(local + "/").absoluteString == local, "a self-hosted server still counts")

    guard !HoloClient.isSelfHosted else { return }
    // What earlier versions saved, for this process only.
    UserDefaults.standard.register(defaults: ["region": "eu", "acceptedRegion": "eu"])
    let client = HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self])
    for (status, said) in [
        (nil, "Can’t reach H’s server. Check your connection and try again."), (503, "H’s server is unavailable right now. Try again in a moment."),
        (403, "This H account doesn’t have access to H Models."), (401, "The H API key was refused."),
    ] as [(Int?, String)] {
        SimulatedServer.status = status
        var message = ""
        do {
            let pool = ModelPool(HoloModels.hosted, limit: 10)
            for try await _ in HedgedCall.stream(client: client, pool: pool, messages: [.user("Hello")], tools: [], options: .init(), hedge: false) {}
        } catch { message = Agent.describe(error) }
        let asked = SimulatedServer.asked()
        check(message == said, "say what happened: \(message)")
        check(asked == HoloModels.hosted.map { _ in "api.hcompany.ai" }, "every model is tried, on the US server only: \(asked)")
        _ = try? await Decide.yes("Ready?", client: client)
        await HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self]).warmUp()
        let others = SimulatedServer.asked()
        check(others.count == 4 && Set(others) == ["api.hcompany.ai"], "so are a yes or no question and the warm-up: \(others)")
    }

    await spokenYesChecks(client)

    // An account that Europe accepted: Europe first, then the US until Europe has had time to recover.
    let saved = Preferences.server
    defer { Preferences.server = saved; SimulatedServer.europe = nil; HServer.leaveEurope(for: 0) }
    Preferences.server = HServer.europe.rawValue
    HServer.leaveEurope(for: 0)
    let european27B = HoloModels.profile(HoloModels.hosted[0])
    check(HServer.current == .europe && !HoloClient.isSelfHosted && !european27B.selfHosted, "H's European server is not a self-hosted one")
    func ask() async -> [String] {
        do { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: .init()) {} } catch {}
        return SimulatedServer.asked()
    }
    for problem in [0, 503, 401, 403, 404] {
        HServer.leaveEurope(for: 0)
        SimulatedServer.status = 200
        SimulatedServer.europe = problem
        let first = await ask(), second = await ask()
        check(first == ["api.eu.hcompany.ai", "api.hcompany.ai"], "Europe fails (\(problem)): the US answers the same request: \(first)")
        check(second == ["api.hcompany.ai"], "then the US alone, without asking Europe again: \(second)")
        check(!european27B.selfHosted, "a profile made before the change is still H's")
    }
    HServer.leaveEurope(for: 0)
    SimulatedServer.europe = 200
    let back = await ask()
    check(back == ["api.eu.hcompany.ai"], "Europe again once it had time to recover: \(back)")
    SimulatedServer.europe = 429
    let limited = await ask()
    check(limited == ["api.eu.hcompany.ai"] && HServer.current == .europe, "a rate limit is not an outage: \(limited)")
    check(
        HServer.tooSlow(pieces: 11, seconds: 3) && !HServer.tooSlow(pieces: 300, seconds: 3) && !HServer.tooSlow(pieces: 1, seconds: 0.5),
        "a server too slow to work with")
}

/// Europe answers once for a key; no answer decides nothing.
private func serverChoiceChecks() async {
    for (status, expected) in [
        (200, .europe), (401, .us), (403, .us), (404, .us), (429, nil), (503, nil), (nil, nil),
    ] as [(Int?, HServer?)] {
        var asked: [String] = []
        let found = await HServer.probe(key: "hk-test") { request in
            asked.append(request.url!.host!)
            check(request.value(forHTTPHeaderField: "Authorization") == "Bearer hk-test", "the key goes in a header")
            guard let status else { throw URLError(.timedOut) }
            return (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        check(found == expected && asked == ["api.eu.hcompany.ai"], "Europe answered \(status ?? 0): \(String(describing: found))")
    }
    let saved = Preferences.server
    Preferences.server = nil
    check(HServer.current == .us, "the US until Europe has accepted the key")
    Preferences.server = saved
}

/// The points of the user's model go on the grid as the client gives a call out. H's are there already.
@MainActor private func clickScaleStreamChecks() async {
    defer { SimulatedServer.streams = [:]; _ = SimulatedServer.asked(); _ = SimulatedServer.sent() }
    SimulatedServer.status = nil  // a host without a stream does not answer
    func clicks(at x: Double, _ y: Double) -> String {
        let function: [String: Any] = ["name": "click", "arguments": #"{"element":"Send","x":\#(x),"y":\#(y)}"#]
        let chunk: [String: Any] = ["choices": [["delta": ["tool_calls": [["index": 0, "id": "c", "function": function] as [String: Any]]]]]]
        return "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: chunk), as: UTF8.self) + "\n\ndata: [DONE]\n\n"
    }
    let screen = Message.user([.jpeg(jpegHeaders(1120, 700)), .text("Click Send")])
    func call(_ port: Int?, _ scale: ClickScale, fallback: Bool = false) async -> HoloClient.ToolCall? {
        var server = ModelServer()
        if let port {
            let url = URL(string: "http://127.0.0.1:\(port)/v1")!
            var facts = ServerFacts()
            facts.clicks = scale
            Preferences.setFacts(facts, url, model: "mine")
            server = ModelServer(base: url, model: "mine", fallbackToH: fallback, timeout: 20)
        }
        var options = HoloClient.Options()
        options.model = port == nil ? HoloModels.main : "mine"
        let client = HoloClient(apiKey: "hk-test", server: server, protocols: [SimulatedServer.self])
        do {
            for try await event in client.stream(messages: [screen], tools: HoloTools.schemas, options: options) {
                if case .toolCall(let call) = event { return call }
            }
        } catch { check(false, "the simulated model answers: \(error)") }
        return nil
    }
    SimulatedServer.streams = ["127.0.0.1": clicks(at: 560, 350)]
    let pixel = await call(8087, .pixels)
    check(pixel?.args["x"] as? Int == 500 && pixel?.args["y"] as? Int == 500, "pixels of the newest screenshot: \(String(describing: pixel?.placed))")
    check(pixel.map { HoloTools.translate(name: $0.name, args: $0.args).lines } == ["click 500,500"], "and so is the click")
    let replayed = Message.assistant("", calls: pixel.map { [$0] } ?? []).json["tool_calls"] as? [[String: Any]]
    let written = (replayed?.first?["function"] as? [String: Any])?["arguments"] as? String
    check(written == pixel?.arguments && written?.contains("560") == true, "the history keeps what the model wrote: \(written ?? "")")
    let grid = await call(8088, .grid)
    check(grid != nil && grid?.placed == nil && grid?.args["x"] as? Double == 560, "a grid model is taken at its word")
    SimulatedServer.streams = ["127.0.0.1": clicks(at: 0.5, 0.25)]
    let unit = await call(8089, .unit)
    check(unit?.args["x"] as? Int == 500 && unit?.args["y"] as? Int == 250, "from 0 to 1: \(String(describing: unit?.placed))")

    // The user's server is down and H answers in its place, then H alone: its points stay.
    SimulatedServer.streams = ["api.hcompany.ai": clicks(at: 560, 350), "api.eu.hcompany.ai": clicks(at: 560, 350)]
    for (port, fallback) in [(8090, true), (nil, false)] as [(Int?, Bool)] {
        let h = await call(port, .pixels, fallback: fallback)
        check(h != nil && h?.placed == nil && h?.args["x"] as? Double == 560, "H's points are not converted: \(String(describing: h?.placed))")
    }
}

/// With a server of the user's own and no leave to use H, nothing goes to H: not a step, a check or a warm-up.
@MainActor func ownServerChecks() async {
    let facts = Preferences.serverFacts
    defer { Preferences.serverFacts = facts; SimulatedServer.status = nil; SimulatedServer.word = nil; _ = SimulatedServer.asked() }
    func client(_ port: Int, fallback: Bool, key: String = "hk-test") -> HoloClient {
        let server = ModelServer(base: URL(string: "http://127.0.0.1:\(port)/v1")!, model: "mine", fallbackToH: fallback, timeout: 20)
        return HoloClient(apiKey: key, server: server, protocols: [SimulatedServer.self])
    }
    func ask(_ client: HoloClient) async -> String {
        var options = HoloClient.Options()
        options.model = "mine"
        do { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: options) {} } catch { return Agent.describe(error) }
        return ""
    }
    let off = client(8080, fallback: false)
    _ = SimulatedServer.asked()
    _ = SimulatedServer.sent()
    for status in [nil, 404, 500, 503, 401] as [Int?] {
        SimulatedServer.status = status
        let said = await ask(off)
        check(said.hasPrefix("Your model server at 127.0.0.1:8080 "), "the failure names the server (\(status ?? 0)): \(said)")
        _ = try? await Decide.yes("Ready?", client: off)
        _ = await off.selectionEvidence(request: "r", proposal: "p", options: ["p"])
        _ = try? await RiskJudge.judge(client: off, model: "mine", request: "r", action: "a", crop: Data([1]))
        await off.warmUp()
        let asked = SimulatedServer.asked()
        check(!asked.isEmpty && asked.allSatisfy { $0 == "127.0.0.1" }, "nothing goes to H (\(status ?? 0)): \(asked)")
    }
    check(!SimulatedServer.sent().contains { $0.contains("hk-test") }, "the H key stays home")
    await clickScaleStreamChecks()

    SimulatedServer.status = nil
    _ = await ask(client(8081, fallback: true))
    let allowed = SimulatedServer.asked()
    check(allowed == ["127.0.0.1", "api.hcompany.ai"], "allowed, H stands in: \(allowed)")
    _ = await ask(client(8082, fallback: true, key: HoloClient.noHKey))
    let keyless = SimulatedServer.asked()
    check(keyless == ["127.0.0.1"], "without an H key there is no H: \(keyless)")

    // The leave is taken back while a task runs: its client asks H no more, also when its server is known to be down.
    for (port, asksFirst) in [(8084, false), (8085, true)] {
        let task = client(port, fallback: true)
        if asksFirst { _ = await ask(task); _ = SimulatedServer.asked() }
        task.forbidFallback()
        let said = await ask(task), asked = SimulatedServer.asked()
        check(
            task.fallbackForbidden && asked == ["127.0.0.1"] && said.hasPrefix("Your model server at 127.0.0.1:\(port) "),
            "taken back, H is not asked: \(asked), \(said)")
    }
    let patient = ModelServer(base: URL(string: "http://127.0.0.1:8086/v1")!, timeout: 900)
    let waiting = HoloClient(apiKey: "hk-test", server: patient)
    check(
        waiting.session.configuration.timeoutIntervalForRequest == 900 && waiting.localSession.configuration.timeoutIntervalForRequest == 900
            && HoloClient(apiKey: "hk-test", server: ModelServer()).session.configuration.timeoutIntervalForRequest == 60,
        "a slow server of the user's own gets its time")

    // No probabilities: the word is asked for, once found out, and it can hold back but not approve.
    Preferences.serverFacts = [:]
    let words = client(8083, fallback: false)
    SimulatedServer.word = "Yes"
    let first = try? await Decide.yes("Ready?", client: words)
    let twice = SimulatedServer.asked().count
    let second = try? await Decide.yes("Ready?", client: words)
    let once = SimulatedServer.asked().count
    check(first?.yes == 1 && first?.measured == false && second?.yes == 1 && twice == 2 && once == 1, "found out once: \(twice), \(once)")
    for (word, expected) in [("A", nil), ("B", false), ("Perhaps", nil)] as [(String, Bool?)] {
        SimulatedServer.word = word
        let answer = await UserAsk.understood("fine by me", question: "Send?", client: words, pool: ModelPool(["mine"], limit: 10))
        check(answer == expected, "“\(word)” from a server without probabilities: \(String(describing: answer))")
    }
}
