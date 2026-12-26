import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Asks a model server whether Hover can work with it, before it is saved: its list of models, then one tiny request with a
/// picture and a tool, both of which every task needs.
public enum ServerCheck {
    public enum Result: Equatable, Sendable {
        /// It answered, with the models it serves. With a model given, that one took a picture and called a tool.
        case ready(models: [String])
        /// The key is wrong or missing.
        case refused
        case unreachable
        /// It serves other models.
        case noModel(models: [String])
        /// The API is at this address, not the one given.
        case needsV1(URL)
        case noImages
        case noTools
        case failed(String)

        public var passed: Bool { if case .ready = self { true } else { false } }

        /// What the Model page says.
        public func sentence(_ base: URL) -> String {
            let name = ServerAddress.name(base)
            return switch self {
            case .ready(let models): models.isEmpty ? "It works." : "Connected: \(models.count) model\(models.count == 1 ? "" : "s")."
            case .refused: "The server at \(name) refused the key."
            case .unreachable: "No answer from \(name). Is the server running, and the address right?"
            case .noModel: "The server does not have that model. Pick one from its list."
            case .needsV1(let url): "The API is at \(url.absoluteString). Add /v1 to the address."
            case .noImages: "This model cannot read pictures, so it cannot see your screen. With llama.cpp, start the server with --mmproj."
            case .noTools: "This server cannot call tools, so Hover cannot act. With llama.cpp, add --jinja; with vLLM, --enable-auto-tool-choice."
            case .failed(let reason): reason
            }
        }
    }

    public struct Report: Sendable {
        public var result: Result
        /// What the test request showed this server needs.
        public var facts = ServerFacts()
    }

    typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    public static func run(base: URL, key: String?, model: String?) async -> Result {
        await report(base: base, key: key, model: model, toolChoice: nil, timeout: 120).result
    }

    public static func report(base: URL, key: String?, model: String?, toolChoice: String?, timeout: TimeInterval) async -> Report {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = max(60, timeout)  // the stricter of this and the request's limit counts
        let session = URLSession(configuration: config, delegate: SameServer(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return await report(base: base, key: key, model: model, toolChoice: toolChoice, timeout: timeout) { request in
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    static func report(base: URL, key: String?, model: String?, toolChoice: String?, timeout: TimeInterval, send: Send) async -> Report {
        if let problem = ServerAddress.problem(base) { return Report(result: .failed(problem.sentence(base))) }
        func request(_ url: URL, _ seconds: TimeInterval) -> URLRequest {
            var request = URLRequest(url: url, timeoutInterval: seconds)
            if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            return request
        }
        /// The models listed at `url`, or the status that came instead.
        func list(_ url: URL) async throws -> (ids: [String]?, status: Int) {
            let (data, status) = try await send(request(url.appendingPathComponent("models"), 10))
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let ids = (json?["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String }
            return (status == 200 ? ids : nil, status)
        }
        let found: (ids: [String]?, status: Int)
        do { found = try await list(base) } catch { return Report(result: .unreachable) }
        if found.status == 401 || found.status == 403 { return Report(result: .refused) }
        let hasV1 = base.pathComponents.contains("v1")
        if found.ids == nil, !hasV1 {
            let longer = base.appendingPathComponent("v1")
            if let other = try? await list(longer), other.ids != nil || other.status == 401 { return Report(result: .needsV1(longer)) }
        }
        if found.status >= 500 { return Report(result: .failed("The server is not ready (\(found.status)). It may still be loading the model.")) }
        guard let model, !model.isEmpty else {
            guard let ids = found.ids else { return Report(result: .failed("No list of models at this address (\(found.status)).")) }
            return Report(result: .ready(models: ids))
        }
        // A server that lists nothing gets the request anyway.
        if let ids = found.ids, !ids.isEmpty, !ids.contains(model) { return Report(result: .noModel(models: ids)) }

        var facts = ServerFacts()
        for _ in 0..<3 {
            var chat = request(base.appendingPathComponent("chat/completions"), timeout)
            chat.httpMethod = "POST"
            chat.setValue("application/json", forHTTPHeaderField: "Content-Type")
            var body = testBody(model: model, toolChoice: toolChoice ?? ServerAddress.toolChoice(base))
            facts.apply(to: &body)
            chat.httpBody = try? JSONSerialization.data(withJSONObject: body)
            let data: Data, status: Int
            do { (data, status) = try await send(chat) } catch {
                let slow = (error as? URLError)?.code == .timedOut
                return Report(result: slow ? .failed(ServerProblem.late(seconds: Int(timeout)).sentence(base)) : .unreachable)
            }
            let text = String(decoding: data.prefix(2000), as: UTF8.self)
            if status == 400 || status == 422 {
                if !facts.noTemplateKwargs, text.contains("chat_template_kwargs") { facts.noTemplateKwargs = true; continue }
                if !facts.maxCompletionTokens, text.contains("max_completion_tokens") { facts.maxCompletionTokens = true; continue }
            }
            return Report(result: read(status: status, data: data, base: base, models: found.ids ?? []), facts: facts)
        }
        return Report(result: .failed("The server refused the test request."), facts: facts)
    }

    static func read(status: Int, data: Data, base: URL, models: [String]) -> Result {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if status == 200 {
            let message = (json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
            guard let message else { return .failed("The server’s answer is not in the OpenAI format.") }
            return (message["tool_calls"] as? [Any])?.isEmpty == false ? .ready(models: models) : .noTools
        }
        if status == 401 || status == 403 { return .refused }
        let said = (json?["error"] as? [String: Any])?["message"] as? String ?? json?["message"] as? String ?? String(decoding: data.prefix(160), as: UTF8.self)
        let low = said.lowercased()
        if ["mmproj", "multimodal", "multi-modal", "image", "vision"].contains(where: low.contains) { return .noImages }
        if ["jinja", "tool"].contains(where: low.contains) { return .noTools }
        if low.contains("model"), ["not found", "does not exist", "not exist"].contains(where: low.contains) { return .noModel(models: models) }
        return .failed(ServerProblem.of(status: status, message: said).sentence(base))
    }

    /// A white square and a tool to call: the least that shows both work.
    static func testBody(model: String, toolChoice: String) -> [String: Any] {
        let square =
            "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAAAAACPAi4CAAAAKUlEQVR42u3MQREAAAwCIPuX1hD77SAA6VEEAoFAIBAIBAKBQCAQfA8Gpwvw4qrwDDIAAAAASUVORK5CYII="
        return [
            "model": model, "max_tokens": 256, "temperature": 0, "stream": false,
            "chat_template_kwargs": ["enable_thinking": false],
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "image_url", "image_url": ["url": "data:image/png;base64," + square]],
                        ["type": "text", "text": "Call the report tool with the colour of this picture."],
                    ],
                ]
            ],
            "tools": [
                [
                    "type": "function",
                    "function": [
                        "name": "report", "description": "Report the colour.",
                        "parameters": ["type": "object", "properties": ["colour": ["type": "string"]], "required": ["colour"]],
                    ],
                ]
            ],
            "tool_choice": toolChoice,
        ]
    }
}

/// A redirect to another server is not followed: it would take the screenshot and the key there.
final class SameServer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let from = task.originalRequest?.url, to = request.url
        completionHandler(from.flatMap { a in to.map { ServerAddress.origin(a) == ServerAddress.origin($0) } } == true ? request : nil)
    }
}
