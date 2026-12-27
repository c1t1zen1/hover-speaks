import Foundation

/// Holo (H Company Models API, OpenAI-compatible chat completions) with streamed function calls.
///
/// Speed choices:
/// - One URLSession kept warm (`warmUp()` opens TLS before the first request, and ramps TCP up with one
///   large request the server turns down), so a request reuses a connection that is already at full speed.
/// - `stream: true`, and every tool call is handed out the moment its JSON arguments close,
///   so the first action can run while the model is still writing the next one.
public final class HoloClient: @unchecked Sendable {
    /// The OpenAI-compatible base URL: `defaults write com.c1t1zen.hoverspeaks baseURL URL`, else HOLO_BASE_URL (environment or
    /// `.env.holo`), else the H Models API. A self-hosted vLLM needs no H key and has no per-minute limit.
    /// H's Models API: the server that took the key (`HServer`).
    public static var defaultBaseURL: String { HServer.current.base }
    /// `HOLO_BASE_URL`, from the environment or `.env.holo`.
    static let environmentAddress = Credentials.key(["HOLO_BASE_URL"], searchFrom: Bundle.main.bundleURL)
    private static var savedURL: String? {
        ModelServer.saved(address: Preferences.baseURL, source: Preferences.modelSource, environment: environmentAddress)
    }
    /// The server in the settings or the environment, if it is not H's. An address that cannot be read still counts as the
    /// user's: its requests fail, and nothing goes to H in its place.
    static var ownURL: URL? { ownServer(savedURL) }
    static func ownServer(_ saved: String?) -> URL? {
        guard let saved, !saved.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        if let url = URL(string: saved.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))), ServerAddress.isH(url),
            HoloModels.url(saved) == nil
        {
            return nil
        }
        return HoloModels.url(saved) ?? ServerAddress.invalid
    }
    public static var baseURL: URL { ModelServer.current.base ?? URL(string: defaultBaseURL)! }
    static func server(_ saved: String?) -> URL { ownServer(saved) ?? URL(string: defaultBaseURL)! }
    /// True when calls go to a self-hosted server rather than the H Models API.
    public static var isSelfHosted: Bool { ModelServer.current.isOwn }
    /// The H key's place in a client that has none: a server of the user's own needs no H account.
    public static let noHKey = "self-hosted"
    /// The key a new client starts with: H's, or none with a server of the user's own. Nil: Hover has no model to ask.
    public static var clientKey: String? { Credentials.holoKey() ?? (ModelServer.current.isOwn ? noHKey : nil) }
    public static var endpoint: URL { baseURL.appendingPathComponent("chat/completions") }
    static var hEndpoint: URL { URL(string: defaultBaseURL + "/chat/completions")! }
    /// While an own server is unreachable and the user allows H, calls go to the H Models API for a minute.
    public static var hFallbackModel: String { Preferences.hFallbackModel }
    /// The server of a model that has its own (an endpoint override). Nil: the chosen server.
    public static func modelServer(_ model: String) -> URL? { HoloModels.overrides[model].flatMap(HoloModels.url) }
    private static let downLock = NSLock()
    nonisolated(unsafe) private static var downUntil: [String: Date] = [:]
    public static func isDown(_ url: URL) -> Bool { downLock.withLock { Date() < (downUntil[ServerAddress.origin(url)] ?? .distantPast) } }
    static func markDown(_ url: URL) { downLock.withLock { downUntil[ServerAddress.origin(url)] = Date().addingTimeInterval(60) } }
    /// Calls that went to the H Models API instead (for benches and logs).
    nonisolated(unsafe) private static var fallbacks = 0
    public static var fallbackCount: Int { downLock.withLock { fallbacks } }
    static func countFallback() { downLock.withLock { fallbacks += 1 } }
    static func unreachable(_ error: Error) -> Bool {
        if let u = error as? URLError {
            return [
                .cannotConnectToHost, .timedOut, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .badServerResponse,
                .resourceUnavailable,
            ].contains(u.code)
        }
        if case HoloError.http(let status, _) = error { return status >= 500 || status == 404 }
        return false
    }

    public struct Options: Sendable {
        public var model = "holo4-35b-a3b"
        public var thinking = false
        public var temperature: Double?
        public var maxTokens = 1024
        /// Dense models only: low, medium or xhigh (how long it thinks when thinking is on).
        public var reasoningEffort: String?
        /// When the consumer stops early (a dropped speculation, a hedge that lost, a stopped task), let the
        /// HTTP response run to its end instead of cancelling it: cancelling mid-stream cost the next call
        /// about 0.5 s (measured), letting it finish 0.03-0.29 s.
        public var letFinish = false
        /// Names the call in network metrics ("step", "spec", "judge").
        public var tag = "call"
        /// The one tool this call may use, by name (a call that can only answer). nil: the server's usual choice.
        public var onlyTool: String?
        /// One conversation's id, sent to the H Models API as `x-session-id`: its gateway then serves every call
        /// of the conversation from the same replica, whose prefix cache holds the conversation so far.
        /// Without it, each call goes to any replica and usually finds nothing cached.
        public var session: String?
        public init() {}
    }

    /// Network timings of one request, from URLSession's task metrics.
    public struct NetMetrics: Sendable {
        public var tag = "", model = ""
        public var proto = "", reused = false, cancelled = false
        /// Connection set-up, if a new connection was opened.
        public var connectMs: Double?, tlsMs: Double?
        /// Request sent → first response byte (network plus the server's queue and prefill).
        public var ttfbMs: Double?
        /// Request sent → last byte.
        public var totalMs: Double?
        /// Client side, before the request goes out: building the JSON body (`buildMs`), then waiting for a
        /// free connection and the URL loading system (`queueMs`, fetch start → request start).
        public var buildMs: Double?, queueMs: Double?, uploadMs: Double?
    }
    /// Called once per request when its metrics are known (at the end of the response, or on cancel).
    nonisolated(unsafe) public static var onMetrics: (@Sendable (NetMetrics) -> Void)?

    final class MetricsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let tag: String, model: String, buildMs: Double
        init(tag: String, model: String, buildMs: Double) { self.tag = tag; self.model = model; self.buildMs = buildMs }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let t = metrics.transactionMetrics.last, let sink = HoloClient.onMetrics else { return }
            func ms(_ a: Date?, _ b: Date?) -> Double? { guard let a, let b else { return nil }; return b.timeIntervalSince(a) * 1000 }
            var m = NetMetrics(tag: tag, model: model)
            m.proto = t.networkProtocolName ?? "?"
            m.reused = t.isReusedConnection
            m.cancelled = (task.error as? URLError)?.code == .cancelled
            m.connectMs = ms(t.connectStartDate, t.connectEndDate)
            m.tlsMs = ms(t.secureConnectionStartDate, t.secureConnectionEndDate)
            m.ttfbMs = ms(t.requestStartDate, t.responseStartDate)
            m.totalMs = ms(t.requestStartDate, t.responseEndDate)
            m.buildMs = buildMs
            m.queueMs = ms(t.fetchStartDate, t.requestStartDate)
            m.uploadMs = ms(t.requestStartDate, t.requestEndDate)
            sink(m)
        }
    }

    public struct ToolCall: Sendable, Equatable {
        public let id: String
        public let name: String
        /// The raw JSON arguments, replayed verbatim in the history.
        public let arguments: String
        /// The arguments with their points on the 0–1000 grid, when the model counts them another way (`ClickScale`).
        public var placed: String?

        public init(id: String, name: String, arguments: String, placed: String? = nil) {
            self.id = id
            self.name = name
            self.arguments = arguments
            self.placed = placed
        }

        /// What Hover acts on.
        public var args: [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data((placed ?? arguments).utf8))) as? [String: Any] ?? [:]
        }
    }

    public struct Usage: Sendable, Equatable {
        public var prompt = 0, cached = 0, completion = 0
        var tokens: TaskCost.Tokens { .init(prompt: prompt, cached: cached, completion: completion) }
    }

    public enum Event: Sendable {
        /// First bytes of the response body.
        case firstByte
        case reasoning(String)
        case content(String)
        /// Display-only prefix of a direct answer. Never an executable tool call.
        case answerPreview(String)
        case toolCall(ToolCall)
        case done(finish: String?, usage: Usage?)
        /// The user's server did not answer and they allow H (`fallbackToH`): this call went to the H Models API.
        case fellBack
    }

    public enum HoloError: Error, LocalizedError {
        case http(Int, String)
        /// 429: the per-model requests-per-minute limit of the key's tier.
        case rateLimited(retryAfter: Double?, String)
        case noKey
        /// The user's own server failed. `sentence` names the problem.
        case ownServer(status: Int?, sentence: String)
        public var errorDescription: String? {
            switch self {
            case .http(let code, let message): return "Holo \(code): \(message)"
            case .rateLimited(_, let message): return "Holo 429: \(message)"
            case .noKey: return "Open the Vault and sign in with H to continue."
            case .ownServer(_, let sentence): return sentence
            }
        }
    }

    let key: String
    /// The model server when this client was made.
    let server: ModelServer
    let session: URLSession
    /// To a server on this Mac, with the same time limits.
    let localSession: URLSession
    private func session(for url: URL) -> URLSession { LocalOnly.isLoopback(url) ? localSession : session }

    /// The user's own server for `model`, if it has one here.
    func ownBase(_ model: String) -> URL? { Self.modelServer(model).flatMap { server.allows($0) ? $0 : nil } ?? server.base }

    /// How the model that answers now counts places. While H stands in for the user's server, its grid.
    var clicks: ClickScale {
        guard let own = server.base, let model = server.model, !(server.fallbackToH && Self.isDown(own)) else { return .grid }
        return Preferences.facts(own, model: model).clicks
    }

    /// Where a short check goes on the user's server, and by what name: H's model names mean nothing there.
    func ownTarget(_ model: String) -> (url: URL, model: String)? {
        let name = HoloModels.hosted.contains(model) ? server.model ?? model : model
        return ownBase(name).map { ($0, name) }
    }

    /// The key of the server at `url`, when there is one. The H key goes to H only.
    func authorize(_ request: inout URLRequest, own url: URL) {
        let token = ServerAddress.isH(url) && url.scheme == "https" ? key : Credentials.ownKey(for: url)
        if let token, token != Self.noHKey { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    }

    /// TCP starts every connection slowly. To a far server (Europe to us-west-2, ~0.16 s per round trip) the first
    /// screenshot request (250 KB) on a fresh connection took 0.78 s and the second 0.32 s, against 0.17 s once the
    /// connection had carried half a megabyte (measured 19 Dec). So the warm-up also sends one 512 KB request that the
    /// server turns down at once (an unknown model: no GPU time, nothing billed); the connection then stays at full speed
    /// through the 20 s keep-alive (checked after 60 s idle). `defaults write com.c1t1zen.hoverspeaks warmRamp -bool NO`
    /// turns it off.
    static let rampBody: Data =
        (try? JSONSerialization.data(withJSONObject: [
            "model": "hover-warmup", "max_tokens": 1,
            "messages": [["role": "user", "content": String(repeating: "x", count: 512 * 1024)]],
        ])) ?? Data()
    static var rampOn: Bool { Preferences.warmRamp }
    private let rampLock = NSLock()
    private let leaveLock = NSLock()
    private var noFallback = false
    private var lastLarge: [String: TimeInterval] = [:]  // host: uptime of the last large request sent there
    private var ramping: Set<String> = []  // hosts with a warm-up under way

    /// The user took back the leave to use H: from now on this client falls back no more, also in a task under way.
    func forbidFallback() { leaveLock.withLock { noFallback = true } }
    /// Stays true: when the user allows H again, `Agent.connect` makes another client.
    var fallbackForbidden: Bool { leaveLock.withLock { noFallback } }

    /// `protocols`: simulated answers, for the self-tests.
    public init(apiKey: String, server: ModelServer = .current, protocols: [AnyClass] = []) {
        key = apiKey
        self.server = server
        let config = URLSessionConfiguration.ephemeral
        // The stricter of the session's limit and the request's counts, and the user's server may be given longer.
        config.timeoutIntervalForRequest = server.isOwn ? max(60, server.timeout) : 60
        config.httpMaximumConnectionsPerHost = 4
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        if !protocols.isEmpty { config.protocolClasses = protocols }
        // Straight to a server on this Mac: a proxy of the network settings cannot take the request elsewhere.
        let direct = config.copy() as! URLSessionConfiguration
        direct.connectionProxyDictionary = [:]
        session = URLSession(configuration: config, delegate: SameServer(), delegateQueue: nil)
        localSession = URLSession(configuration: direct, delegate: SameServer(), delegateQueue: nil)
    }

    /// Opens TLS connections ahead of the first real request, two at once so a call that starts while another
    /// is still streaming (a speculation left to finish, a hedge) does not pay a handshake; then ramps one up (`ramp`).
    public func warmUp(connections: Int = 2) async {
        var request = URLRequest(url: (server.base ?? URL(string: HServer.current.base)!).appendingPathComponent("models"))
        guard server.allows(request.url), let url = request.url else { return }
        if let own = server.base {
            guard ServerAddress.problem(own) == nil else { return }
            authorize(&request, own: own)
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let session = session(for: url), ready = request
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<max(1, connections) { group.addTask { _ = try? await session.data(for: ready) } }
        }
        // Not to the user's server: llama.cpp serves whatever name it is given, and would read the whole 512 KB.
        if server.base == nil { await ramp(Self.hEndpoint) }
    }

    /// Sends the 512 KB warm-up (`rampBody`) to `url` unless a large request went to its host in the last minute.
    public func ramp(_ url: URL) async {
        guard Self.rampOn, server.allows(url), LocalOnly.allows(url) else { return }
        let host = url.host ?? ""
        let go: Bool = rampLock.withLock {
            let now = ProcessInfo.processInfo.systemUptime
            guard !ramping.contains(host), now - (lastLarge[host] ?? -1e9) > 60 else { return false }
            ramping.insert(host); lastLarge[host] = now
            return true
        }
        guard go else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        if url == Self.hEndpoint { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") } else { authorize(&request, own: url) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.rampBody
        _ = try? await session(for: url).data(for: request)
        rampLock.withLock { _ = ramping.remove(host) }
    }

    /// A request first waits (at most 1.5 s) for a warm-up still under way to its host: sent alongside it, the request
    /// would open a second, cold connection (the servers speak HTTP/1.1).
    func afterRamp(_ url: URL) async {
        let host = url.host ?? ""
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        while rampLock.withLock({ ramping.contains(host) }), ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        rampLock.withLock { lastLarge[host] = ProcessInfo.processInfo.systemUptime }
    }

    public func body(messages: [Message], tools: [[String: Any]], options: Options) -> [String: Any] {
        let profile = HoloModels.profile(options.model, server: server.base)
        var body: [String: Any] = [
            "model": options.model,
            "messages": messages.map(\.json),
            "stream": true,
            "stream_options": ["include_usage": true],
            "max_tokens": options.maxTokens,
            "temperature": options.temperature ?? (options.thinking ? 0.8 : 0.0),
            "chat_template_kwargs": ["enable_thinking": options.thinking],
        ]
        if options.thinking, let effort = options.reasoningEffort, HoloModels.dense.contains(options.model) { body["reasoning_effort"] = effort }
        if !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = options.onlyTool.map { ["type": "function", "function": ["name": $0]] as Any } ?? profile.toolChoice
        }
        return body
    }

    /// Streams one completion. Cancelling the consuming task cancels the HTTP request, unless
    /// `options.letFinish`: then the response is read to its end and dropped.
    /// The conversation's id goes only to the H Models API, whose gateway pins a session to one replica.
    static func identify(_ request: inout URLRequest, session: String?, onH: Bool) {
        guard onH, let session, !session.isEmpty else { return }
        request.setValue(session, forHTTPHeaderField: "x-session-id")
    }

    public func stream(messages: [Message], tools: [[String: Any]], options: Options) -> AsyncThrowingStream<Event, Error> {
        stream(body(messages: messages, tools: tools, options: options), options: options)
    }

    /// Streams the answer to a body built before (`RecordedRequest`).
    public func stream(_ payload: [String: Any], options: Options) -> AsyncThrowingStream<Event, Error> {
        let entered = ProcessInfo.processInfo.systemUptime
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Event.self)
        let task = Task { [key, server, self] in
            // The user's server, once a request has gone to it: a failure from then on is theirs, not H's.
            var sentTo: URL?
            var metered: Int?  // the call under way, for the task's cost
            var clicks = ClickScale.grid  // how the model that answers counts its points
            do {
                // The server other than the H Models API, if any: the model's own, else the user's. A request that fails
                // there fails; it goes to H only if the user allows that, since it carries their screen.
                let own = self.ownBase(options.model)
                let hasHKey = key != Self.noHKey
                func open(onH: Bool) async throws -> (URLSession.AsyncBytes, URLResponse, call: Int) {
                    var body = payload
                    if onH && own != nil { body["model"] = Self.hFallbackModel }
                    let isH = onH || own == nil
                    let url = isH ? Self.hEndpoint : own!.appendingPathComponent("chat/completions")
                    guard server.allows(url) else { throw LocalOnly.Refused() }
                    let inEurope = url.absoluteString.hasPrefix(HServer.europe.base)
                    if !isH, let problem = ServerAddress.problem(own!) {
                        throw HoloError.ownServer(status: nil, sentence: problem.sentence(own!))
                    }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    if isH { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") } else { self.authorize(&request, own: url) }
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    Self.identify(&request, session: options.session, onH: isH)
                    if inEurope { request.timeoutInterval = 15 }  // a cold server can take ~10 s
                    if !isH {
                        request.timeoutInterval = server.timeout
                        let facts = Preferences.facts(own!, model: body["model"] as? String ?? options.model)
                        facts.apply(to: &body)
                        clicks = facts.clicks
                        sentTo = own
                    }
                    request.httpBody = try ToolJSON.body(body)
                    await self.afterRamp(url)
                    let built = (ProcessInfo.processInfo.systemUptime - entered) * 1000
                    let answer: (URLSession.AsyncBytes, URLResponse)
                    let call = CallMeter.shared.begin(model: body["model"] as? String ?? options.model, server: url)
                    do {
                        answer = try await self.session(for: url).bytes(
                            for: request,
                            delegate: MetricsDelegate(
                                tag: options.tag, model: body["model"] as? String ?? options.model, buildMs: built))
                    } catch {
                        Self.meterFailed(call, error)
                        guard inEurope, Self.unreachable(error), !Task.isCancelled else { throw error }
                        HServer.leaveEurope()
                        return try await open(onH: onH)
                    }
                    let (bytes, response) = answer
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    // Europe is down or refuses the account: the same request goes to the US.
                    if inEurope && (status >= 500 || [401, 403, 404].contains(status)) {
                        CallMeter.shared.drop(call)
                        HServer.leaveEurope()
                        return try await open(onH: onH)
                    }
                    return (bytes, response, call)
                }
                func mayFallBack(_ status: Int?) -> Bool { !self.fallbackForbidden && server.mayUseH(hasHKey: hasHKey, status: status) }
                func fallBack() async throws -> (URLSession.AsyncBytes, URLResponse, call: Int) {
                    Self.countFallback()
                    sentTo = nil
                    clicks = .grid  // H's points are on it already
                    continuation.yield(.fellBack)
                    return try await open(onH: true)
                }
                let (bytes, response): (URLSession.AsyncBytes, URLResponse)
                let call: Int
                if let own, mayFallBack(nil), Self.isDown(own) {
                    (bytes, response, call) = try await fallBack()
                } else if let own {
                    var opened: (URLSession.AsyncBytes, URLResponse, call: Int)?
                    do {
                        opened = try await open(onH: false)
                    } catch  where Self.unreachable(error) && mayFallBack(nil) && !Task.isCancelled {
                        opened = nil
                    }
                    let status = (opened?.1 as? HTTPURLResponse)?.statusCode
                    if let opened, status == 200 || !mayFallBack(status) {
                        (bytes, response, call) = opened
                    } else {
                        if let opened { CallMeter.shared.drop(opened.call) }
                        Self.markDown(own)
                        (bytes, response, call) = try await fallBack()
                    }
                } else {
                    (bytes, response, call) = try await open(onH: true)
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    CallMeter.shared.drop(call)  // turned down: not billed
                    var text = ""
                    for try await line in bytes.lines { text += line; if text.count > 600 { break } }
                    if status == 429 {
                        let after = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                        throw HoloError.rateLimited(retryAfter: after, Self.errorMessage(text))
                    }
                    if let sentTo {
                        let problem = ServerProblem.of(status: status, message: Self.errorMessage(text))
                        throw HoloError.ownServer(status: status, sentence: problem.sentence(sentTo))
                    }
                    throw HoloError.http(status, Self.errorMessage(text))
                }
                metered = call
                continuation.yield(.firstByte)
                // The one place where a model's points go on the grid: before anything, a safety check included, reads them.
                let picture = clicks == .pixels ? ClickScale.screenSize(in: payload) : nil
                func give(_ event: Event) {
                    guard case .toolCall(var call) = event else { continuation.yield(event); return }
                    call.placed = clicks.onGrid(call.arguments, tool: call.name, picture: picture)
                    continuation.yield(.toolCall(call))
                }
                var parser = HoloStreamParser()
                let inEurope = response.url?.absoluteString.hasPrefix(HServer.europe.base) == true
                let started = ProcessInfo.processInfo.systemUptime
                var pieces = 0
                for try await line in bytes.lines {
                    pieces += 1
                    if inEurope, HServer.tooSlow(pieces: pieces, seconds: ProcessInfo.processInfo.systemUptime - started) {
                        HServer.leaveEurope()  // from the next request on: this answer has begun
                    }
                    for event in parser.feed(line) { give(event) }
                    if parser.finished { break }
                }
                for event in parser.finish() {
                    // Counted before the caller learns the call is over.
                    if case .done(_, let usage) = event { CallMeter.shared.end(call, tokens: usage.map(\.tokens)) }
                    give(event)
                }
                continuation.finish()
            } catch {
                if let metered { CallMeter.shared.end(metered, tokens: nil) }
                if let sentTo, let failure = error as? URLError, failure.code != .cancelled {
                    let problem: ServerProblem =
                        failure.code == .timedOut ? .late(seconds: Int(server.timeout)) : OwnServer.isBlockedHTTP(failure) ? .blockedHTTP : .silent
                    continuation.finish(throwing: HoloError.ownServer(status: nil, sentence: problem.sentence(sentTo)))
                } else {
                    continuation.finish(throwing: error)
                }
            }
        }
        let letFinish = options.letFinish
        continuation.onTermination = { _ in if !letFinish { task.cancel() } }
        return stream
    }

    /// A request that never left costs nothing. After a time-out or a cancelled wait the server may still have worked.
    static func meterFailed(_ call: Int, _ error: Error) {
        let unsent: [URLError.Code] = [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed]
        if let e = error as? URLError, unsent.contains(e.code) { CallMeter.shared.drop(call) } else { CallMeter.shared.end(call, tokens: nil) }
    }

    /// One whole (not streamed) completion, counted in the task's cost.
    func metered(_ request: URLRequest, model: String) async throws -> (Data, URLResponse) {
        guard server.allows(request.url), let url = request.url else { throw LocalOnly.Refused() }
        let call = CallMeter.shared.begin(model: model, server: url)
        do {
            let (data, response) = try await session(for: url).data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                CallMeter.shared.end(call, tokens: TaskCost.Tokens(usage: json?["usage"]))
            } else {
                CallMeter.shared.drop(call)
            }
            return (data, response)
        } catch {
            Self.meterFailed(call, error)
            throw error
        }
    }

    static func errorMessage(_ body: String) -> String {
        if let data = body.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            if let e = json["error"] as? [String: Any], let m = e["message"] as? String { return m }
            if let m = json["detail"] as? String { return m }
            if let m = json["message"] as? String { return m }
        }
        return String(body.prefix(200))
    }
}

/// Server-sent chat-completion chunks → events. A tool call is emitted as soon as its
/// arguments parse as a complete JSON object, not at the end of the response.
public struct HoloStreamParser {
    private struct Partial { var id = "", name = "", arguments = "", emitted = false }
    private var calls: [Int: Partial] = [:]
    private var usage: HoloClient.Usage?
    private var finishReason: String?
    public private(set) var finished = false

    public init() {}

    public mutating func feed(_ line: String) -> [HoloClient.Event] {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("data:") else { return [] }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { finished = true; return [] }
        guard let data = payload.data(using: .utf8),
            let chunk = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        var out: [HoloClient.Event] = []
        if let u = chunk["usage"] as? [String: Any] {
            var usage = HoloClient.Usage()
            usage.prompt = u["prompt_tokens"] as? Int ?? 0
            usage.completion = u["completion_tokens"] as? Int ?? 0
            usage.cached = (u["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0
            self.usage = usage
        }
        for choice in chunk["choices"] as? [[String: Any]] ?? [] {
            if let f = choice["finish_reason"] as? String { finishReason = f }
            guard let delta = choice["delta"] as? [String: Any] else { continue }
            if let r = (delta["reasoning"] ?? delta["reasoning_content"]) as? String, !r.isEmpty { out.append(.reasoning(r)) }
            if let c = delta["content"] as? String, !c.isEmpty { out.append(.content(c)) }
            for call in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let index = call["index"] as? Int ?? 0
                var p = calls[index] ?? Partial()
                if let id = call["id"] as? String, !id.isEmpty { p.id = id }
                if let fn = call["function"] as? [String: Any] {
                    if let n = fn["name"] as? String { p.name += n }
                    if let a = fn["arguments"] as? String { p.arguments += a }
                }
                if !p.emitted, !p.name.isEmpty, Self.isCompleteObject(p.arguments) {
                    p.emitted = true
                    out.append(.toolCall(.init(id: p.id.isEmpty ? "call_\(index)" : p.id, name: p.name, arguments: p.arguments)))
                } else if !p.emitted, index == 0, calls.count <= 1, p.name == "answer",
                    let preview = Self.answerPrefix(p.arguments)
                {
                    out.append(.answerPreview(preview))
                }
                calls[index] = p
            }
        }
        return out
    }

    /// End of stream: hand out calls whose arguments never closed cleanly, then `done`.
    public mutating func finish() -> [HoloClient.Event] {
        var out: [HoloClient.Event] = []
        for index in calls.keys.sorted() {
            guard var p = calls[index], !p.emitted, !p.name.isEmpty else { continue }
            p.emitted = true; calls[index] = p
            out.append(
                .toolCall(
                    .init(
                        id: p.id.isEmpty ? "call_\(index)" : p.id, name: p.name,
                        arguments: p.arguments.isEmpty ? "{}" : p.arguments)))
        }
        out.append(.done(finish: finishReason, usage: usage))
        return out
    }

    /// Close only the open JSON string in a copy. The decoder waits out split
    /// escapes and surrogate pairs. Never show raw JSON, other fields or reasoning.
    private static func answerPrefix(_ partial: String) -> String? {
        guard partial.utf8.count <= 16_384,
            let fields = try? JSONDecoder().decode([String: String].self, from: Data((partial + "\"}").utf8)),
            fields.count == 1, let text = fields["content"] ?? fields["text"]
        else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func isCompleteObject(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{"), t.hasSuffix("}") else { return false }
        return (try? JSONSerialization.jsonObject(with: Data(t.utf8))) is [String: Any]
    }
}

// Separate from streaming tool generation. It goes where the task's model is, and nowhere else.
extension HoloClient {
    func selectionEvidence(
        request: String, proposal: String, options: [String],
        model: String = HoloModels.main
    ) async -> SelectionEvidence? {
        guard !Task.isCancelled else { return nil }
        let own = ownTarget(model)
        var r = URLRequest(url: Self.hEndpoint, timeoutInterval: server.limit(2))
        if let own {
            guard ServerAddress.problem(own.url) == nil else { return nil }
            r.url = own.url.appendingPathComponent("chat/completions")
            authorize(&r, own: own.url)
        } else {
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            var body = try SelectionEvidence.body(request: request, proposal: proposal, options: options, model: own?.model ?? model)
            if let own, var fields = try JSONSerialization.jsonObject(with: body) as? [String: Any] {
                Preferences.facts(own.url, model: own.model).apply(to: &fields)
                body = try JSONSerialization.data(withJSONObject: fields)
            }
            r.httpBody = body
            let (data, response) = try await metered(r, model: own?.model ?? model)
            guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return SelectionEvidence.parse(data)
        } catch { return nil }
    }
}

extension ModelServer {
    /// As the settings are now. A model with its own endpoint counts as the user's server when it is the chosen one.
    public static var current: ModelServer {
        let model = Preferences.chosenModel
        return ModelServer(
            base: HoloClient.ownURL ?? model.flatMap { HoloClient.modelServer($0) }, model: model,
            fallbackToH: Preferences.fallbackToH, timeout: Preferences.ownServerTimeout)
    }
}
