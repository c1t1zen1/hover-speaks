import Foundation

/// Quick yes/no judgments on Holo, with a probability instead of a guess.
///
/// One token, no thinking: Holo answers "Yes" or "No" and the API returns the log-probabilities of its
/// top tokens, so P(yes) comes out of a single short call (about 0.4 s for text on holo4-27b from Paris).
/// A judgment runs beside the main call, never in front of it: the main call starts at once and only its
/// first action waits for the verdict.
public enum Decide {
    public static let model = HoloModels.main

    public struct Verdict: Sendable {
        /// P(yes), from the log-probabilities of the yes and no tokens (renormalised over the two).
        public var yes: Double
        public var ms: Int
        /// False: the server gives no probabilities, and `yes` is 1 or 0 from the word it answered. Too little to approve an action on.
        public var measured = true
    }

    public enum DecideError: Error { case noAnswer, http(Int) }

    /// P(yes) for a question answered with one word. `image`: an optional JPEG shown with it.
    public static func yes(
        _ question: String, image: Data? = nil, client: HoloClient, model: String = Decide.model,
        timeout: TimeInterval = 2.0
    ) async throws -> Verdict {
        let t0 = ProcessInfo.processInfo.systemUptime
        let reply = try await firstToken(
            question + "\nAnswer with one word: Yes or No.", image: image, client: client,
            model: model, timeout: timeout)
        let p: Double, measured: Bool
        switch reply {
        case .probabilities(let data):
            guard let found = probability(fromResponse: data) else { throw DecideError.noAnswer }
            (p, measured) = (found, true)
        case .word(let text):
            guard let found = WordAnswer.yesNo(text) else { throw DecideError.noAnswer }
            (p, measured) = (found ? 1 : 0, false)
        }
        return Verdict(yes: p, ms: Int((ProcessInfo.processInfo.systemUptime - t0) * 1000), measured: measured)
    }

    /// The same from the first model of the pool that answers.
    static func yes(_ question: String, client: HoloClient, pool: ModelPool) async throws -> Verdict {
        try await first(of: pool) { try await yes(question, client: client, model: $0) }
    }

    static func choose(_ question: String, among letters: [String], client: HoloClient, pool: ModelPool) async throws -> Choice {
        try await first(of: pool) { try await choose(question, among: letters, client: client, model: $0) }
    }

    private static func first<T>(of pool: ModelPool, _ call: (String) async throws -> T) async throws -> T {
        var tried: Set<String> = [], failure: Error = DecideError.noAnswer
        while let model = pool.pick(excluding: tried, preferred: Decide.model) {
            try Task.checkCancellation()
            tried.insert(model)
            pool.noteCall(model)
            do { return try await call(model) } catch { failure = error }
        }
        throw failure
    }

    /// One choice among a few, each named by a single letter: the probability of each letter, from the same one-token
    /// call as `yes` (the API returns at most 5 top tokens, so at most 5 choices).
    public struct Choice: Sendable {
        public var p: [String: Double]
        public var ms: Int
        /// False: the server gives no probabilities, and the letter it answered has all of it.
        public var measured = true
    }

    public static func choose(
        _ question: String, among letters: [String], client: HoloClient, model: String = Decide.model,
        timeout: TimeInterval = 2.0
    ) async throws -> Choice {
        let t0 = ProcessInfo.processInfo.systemUptime
        let reply = try await firstToken(
            question + "\nAnswer with one letter: " + letters.joined(separator: ", ") + ".",
            image: nil, among: letters, client: client, model: model, timeout: timeout)
        let p: [String: Double], measured: Bool
        switch reply {
        case .probabilities(let data):
            guard let found = distribution(fromResponse: data, letters: letters) else { throw DecideError.noAnswer }
            (p, measured) = (found, true)
        case .word(let text):
            guard let found = WordAnswer.letter(text, among: letters) else { throw DecideError.noAnswer }
            (p, measured) = ([found: 1], false)
        }
        return Choice(p: p, ms: Int((ProcessInfo.processInfo.systemUptime - t0) * 1000), measured: measured)
    }

    private enum Reply {
        case probabilities(Data)
        case word(String)
    }

    /// The completion of one token, with the log-probabilities of its top candidates. A server of the user's own that gives
    /// none is asked for the word instead; which of the two it takes is found out once and remembered.
    private static func firstToken(
        _ prompt: String, image: Data?, among choices: [String]? = nil, client: HoloClient, model: String,
        timeout: TimeInterval
    ) async throws -> Reply {
        var content: [[String: Any]] = []
        if let image { content.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + image.base64EncodedString()]]) }
        content.append(["type": "text", "text": prompt])
        var body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": content]],
            "max_tokens": 1, "temperature": 0, "logprobs": true, "top_logprobs": 5,  // the API allows at most 5
            "chat_template_kwargs": ["enable_thinking": false],
        ]
        // The server only lets the choices through: no probability is lost on the start of a sentence.
        if let choices { body["structured_outputs"] = ["choice": choices] }
        guard let own = client.ownTarget(model) else {
            var request = URLRequest(url: HoloClient.hEndpoint)
            request.timeoutInterval = timeout
            request.setValue("Bearer \(client.key)", forHTTPHeaderField: "Authorization")
            return .probabilities(try await post(body, request, client))
        }
        guard ServerAddress.problem(own.url) == nil else { throw DecideError.noAnswer }
        var request = URLRequest(url: own.url.appendingPathComponent("chat/completions"))
        request.timeoutInterval = client.server.limit(timeout)
        client.authorize(&request, own: own.url)
        var facts = Preferences.facts(own.url, model: own.model)
        body["model"] = own.model
        body["structured_outputs"] = nil
        facts.apply(to: &body)
        if facts.logprobs != false {
            do {
                let data = try await post(body, request, client)
                let has = topTokens(fromResponse: data)?.isEmpty == false
                if facts.logprobs != has { facts.logprobs = has; Preferences.setFacts(facts, own.url, model: own.model) }
                if has { return .probabilities(data) }
            } catch DecideError.http(let status) where status == 400 || status == 422 {
                // Perhaps it refuses `logprobs`: the word shows it, and only then is that remembered.
            }
        }
        body["logprobs"] = nil
        body["top_logprobs"] = nil
        // Room for the empty reasoning block some models write first.
        body[facts.maxCompletionTokens ? "max_completion_tokens" : "max_tokens"] = 16
        let data = try await post(body, request, client)
        guard let text = WordAnswer.content(data) else { throw DecideError.noAnswer }
        if facts.logprobs == nil { facts.logprobs = false; Preferences.setFacts(facts, own.url, model: own.model) }
        return .word(text)
    }

    private static func post(_ body: [String: Any], _ request: URLRequest, _ client: HoloClient) async throws -> Data {
        var request = request
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await client.metered(request, model: body["model"] as? String ?? "")
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw DecideError.http(status) }
        return data
    }

    /// The top candidates of the first token: (token, probability).
    static func topTokens(fromResponse data: Data) -> [(token: String, p: Double)]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choice = (json["choices"] as? [[String: Any]])?.first,
            let first = ((choice["logprobs"] as? [String: Any])?["content"] as? [[String: Any]])?.first,
            let tops = first["top_logprobs"] as? [[String: Any]]
        else { return nil }
        return tops.compactMap { t in
            guard let token = t["token"] as? String, let lp = (t["logprob"] as? Double) ?? (t["logprob"] as? Int).map(Double.init) else { return nil }
            return (token.trimmingCharacters(in: .whitespacesAndNewlines), exp(lp))
        }
    }

    /// The probability of each letter, renormalised over the letters, only when they account for at least half the
    /// distribution (otherwise the model was not answering the question).
    public static func distribution(fromResponse data: Data, letters: [String]) -> [String: Double]? {
        guard let tops = topTokens(fromResponse: data) else { return nil }
        var p: [String: Double] = [:]
        for t in tops {
            let key = t.token.trimmingCharacters(in: .punctuationCharacters).uppercased()
            if letters.contains(key) { p[key, default: 0] += t.p }
        }
        let total = p.values.reduce(0, +)
        guard (0.5...1.001).contains(total) else { return nil }
        return p.mapValues { $0 / total }
    }

    /// P(yes) from a chat completion with `top_logprobs`: the yes-like and no-like tokens' probabilities,
    /// renormalised only when those tokens account for at least half the distribution.
    public static func probability(fromResponse data: Data) -> Double? {
        guard let tops = topTokens(fromResponse: data) else { return nil }
        var yes = 0.0, no = 0.0
        for t in tops {
            let w = t.token.lowercased()
            if ["yes", "true"].contains(w) { yes += t.p } else if ["no", "false"].contains(w) { no += t.p }
        }
        guard (0.5...1.001).contains(yes + no) else { return nil }
        return yes / (yes + no)
    }

    /// Hands-free listening hears the whole room: is this sentence a request to the assistant, or talk with
    /// someone else (a colleague, a call, thinking aloud)? `lastRequest`: what the assistant was asked last.
    public static func addressedQuestion(_ text: String, app: String?, lastRequest: String?, asked: String? = nil) -> String {
        var q =
            "The user has turned on the microphone to talk to the assistant that operates the Mac: it opens apps and sites, clicks, "
            + "types, writes and sends messages, searches, scrolls, reads the screen and answers questions about it. Most of what it "
            + "hears is for the assistant. Sometimes the user talks with a colleague, on a call or to themselves instead."
        if let app { q += "\nThe app in front: \(app)." }
        if let lastRequest { q += "\nThe last order the assistant received: \u{201C}\(lastRequest)\u{201D}." }
        if let asked {
            q +=
                "\nThe assistant has just asked the user: \u{201C}\(asked)\u{201D}. Words that answer it, even a name, a number or a "
                + "single word, are for the assistant. Words that do not answer it are judged as usual."
        }
        q += "\nJust heard: \u{201C}\(text)\u{201D}"
        q +=
            "\nIs this for the assistant? Orders, corrections, answers and questions are, when the Mac, the screen, the web or general "
            + "knowledge can answer them. So are small talk that would suit an AI (\u{201C}what are you?\u{201D}, \u{201C}do you like jazz?\u{201D}, "
            + "\u{201C}tell me something funny\u{201D}) and asking its opinion of what is on screen. Social talk, plans, opinions, talk on a call or to an "
            + "audience, and questions about people around the user or what they did, saw or think (\u{201C}where do we eat?\u{201D}, "
            + "\u{201C}are you hungry?\u{201D}, \u{201C}can you send me the doc?\u{201D} said to a colleague) are not."
        return q
    }
}
