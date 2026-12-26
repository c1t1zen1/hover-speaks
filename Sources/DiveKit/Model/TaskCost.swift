import Foundation

/// What a task cost: the tokens the server reported for each of its model calls, priced when the price is known. A price is
/// never guessed: a model without one is shown in tokens, and a total that misses a call is marked "at least".
public struct TaskCost: Sendable, Equatable {
    public struct Tokens: Sendable, Equatable {
        public var prompt = 0, cached = 0, completion = 0
        public init(prompt: Int = 0, cached: Int = 0, completion: Int = 0) {
            self.prompt = prompt; self.cached = cached; self.completion = completion
        }
        /// The `usage` of an OpenAI-style response, nil without one.
        public init?(usage: Any?) {
            guard let u = usage as? [String: Any], let prompt = u["prompt_tokens"] as? Int else { return nil }
            self.prompt = prompt
            completion = u["completion_tokens"] as? Int ?? 0
            cached = (u["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0
        }
    }

    /// Dollars per million tokens.
    public struct Price: Sendable, Equatable {
        public var input: Double, cached: Double, output: Double
        public func dollars(_ t: Tokens) -> Double {
            let hit = min(max(0, t.cached), t.prompt)
            return (Double(t.prompt - hit) * input + Double(hit) * cached + Double(t.completion) * output) / 1_000_000
        }
    }

    /// H's published prices (hub.hcompany.ai/models.md), for calls to H's servers only. `holo4-27b-hover` has none.
    public static let pricesChecked = "2026-12-25"
    public static let hPrices: [String: Price] = [
        "holo4-27b": Price(input: 0.40, cached: 0.04, output: 3.00),
        "holo4-35b-a3b": Price(input: 0.30, cached: 0.03, output: 2.00),
    ]

    /// The user's own prices (the `prices` preference), by model: "input,cached,output" or "input,output", in dollars per
    /// million tokens, as text or as a list of numbers.
    static func userPrice(_ value: Any?) -> Price? {
        let numbers: [Double]
        if let text = value as? String {
            let parts = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard !parts.contains(nil) else { return nil }
            numbers = parts.compactMap { $0 }
        } else if let list = value as? [Any] {
            let read = list.map { ($0 as? Double) ?? ($0 as? Int).map(Double.init) ?? ($0 as? String).flatMap(Double.init) }
            guard !read.contains(nil) else { return nil }
            numbers = read.compactMap { $0 }
        } else {
            return nil
        }
        guard numbers.allSatisfy({ $0 >= 0 && $0.isFinite }) else { return nil }
        switch numbers.count {
        case 2: return Price(input: numbers[0], cached: numbers[0], output: numbers[1])
        case 3: return Price(input: numbers[0], cached: numbers[1], output: numbers[2])
        default: return nil
        }
    }

    public enum Billing: Equatable, Sendable { case priced(Price), free, unknown }

    /// The user's price first. Then: a server on this Mac or a private address is free; H's servers have H's prices.
    public static func billing(model: String, server: URL, prices: [String: Any]) -> Billing {
        if let price = userPrice(prices[model]) { return .priced(price) }
        if isPrivate(server) { return .free }
        let host = server.host?.lowercased() ?? ""
        if host == "hcompany.ai" || host.hasSuffix(".hcompany.ai"), let price = hPrices[model] { return .priced(price) }
        return .unknown
    }

    /// This Mac or an address of a private network. A name that only looks local is not enough.
    public static func isPrivate(_ url: URL) -> Bool {
        var host = url.host?.lowercased() ?? ""
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }
        if host.contains(":") { return host == "::1" || ["fc", "fd", "fe8", "fe9", "fea", "feb"].contains { host.hasPrefix($0) } }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard parts.count == 4, !parts.contains(nil) else { return false }
        let a = parts[0]!, b = parts[1]!
        return a == 127 || a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 169 && b == 254)
    }

    public private(set) var calls = 0
    /// Calls that ended without saying what they used, and that may have cost something.
    public private(set) var unreported = 0
    public private(set) var tokens = Tokens()
    public private(set) var dollars = 0.0
    private var pricedCalls = 0, freeCalls = 0, unpricedTokens = 0

    public init() {}

    public mutating func add(model: String, server: URL, tokens used: Tokens?, prices: [String: Any] = [:]) {
        calls += 1
        if let used {
            tokens.prompt += used.prompt; tokens.cached += used.cached; tokens.completion += used.completion
        }
        switch Self.billing(model: model, server: server, prices: prices) {
        case .free: freeCalls += 1
        case .priced(let price):
            guard let used else { unreported += 1; return }
            pricedCalls += 1
            dollars += price.dollars(used)
        case .unknown:
            guard let used else { unreported += 1; return }
            unpricedTokens += used.prompt + used.completion
        }
    }

    /// "$0.004", "12k tokens", "at least $0.004", "free on your server"; nil when no model was called.
    public func amount(french: Bool) -> String? {
        var parts: [String] = []
        if pricedCalls > 0 { parts.append(Self.money(dollars, french: french)) }
        if unpricedTokens > 0 { parts.append(Self.count(unpricedTokens, french: french) + (french ? " jetons" : " tokens")) }
        if parts.isEmpty {
            if unreported > 0 { return french ? "coût inconnu" : "cost unknown" }
            return freeCalls > 0 ? (french ? "gratuit sur votre serveur" : "free on your server") : nil
        }
        let total = parts.joined(separator: " + ")
        return unreported > 0 ? (french ? "au moins " : "at least ") + total : total
    }

    /// "14 s · 6 steps · $0.004"
    public func line(seconds: Double, steps: Int, french: Bool) -> String {
        var parts = ["\(max(1, Int(seconds.rounded()))) s"]
        if steps > 0 { parts.append("\(steps) " + (french ? "étape" : "step") + (steps > 1 ? "s" : "")) }
        if let amount = amount(french: french) { parts.append(amount) }
        return parts.joined(separator: " · ")
    }

    private static func decimal(_ text: String, french: Bool) -> String { french ? text.replacingOccurrences(of: ".", with: ",") : text }

    static func money(_ dollars: Double, french: Bool) -> String {
        let number = decimal(String(format: dollars >= 1 ? "%.2f" : dollars >= 0.001 || dollars == 0 ? "%.3f" : "%.4f", dollars), french: french)
        return french ? number + " $" : "$" + number
    }

    static func count(_ n: Int, french: Bool) -> String {
        if n < 1000 { return "\(n)" }
        if n < 10_000 { return decimal(String(format: "%.1fk", Double(n) / 1000), french: french) }
        if n < 999_500 { return "\(Int((Double(n) / 1000).rounded()))k" }
        return decimal(String(format: "%.1fM", Double(n) / 1_000_000), french: french)
    }
}

/// The model calls under way and done, until a task takes its own. Thread safe: calls start and end anywhere.
public final class CallMeter: @unchecked Sendable {
    public static let shared = CallMeter()

    private struct Call {
        var id: Int, at: TimeInterval
        var model: String, server: URL
        var open = true
        var tokens: TaskCost.Tokens?
    }
    private let lock = NSLock()
    private var calls: [Call] = []
    private var next = 0
    /// Calls outside any task (a microphone left open in a talking room) must not pile up for ever.
    private static let kept = 2000

    public init() {}

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A request is about to go to the model.
    public func begin(model: String, server: URL, at: TimeInterval? = nil) -> Int {
        lock.withLock {
            next += 1
            calls.append(Call(id: next, at: at ?? Self.now, model: model, server: server))
            if calls.count > Self.kept { calls.removeFirst(calls.count - Self.kept) }
            return next
        }
    }

    /// The call is over. `tokens` nil: it may have been billed, but the server did not say how much.
    public func end(_ id: Int, tokens: TaskCost.Tokens?) {
        lock.withLock {
            guard let i = calls.firstIndex(where: { $0.id == id }) else { return }
            calls[i].open = false; calls[i].tokens = tokens
        }
    }

    /// The server turned the request down or was never reached: nothing to count.
    public func drop(_ id: Int) { lock.withLock { calls.removeAll { $0.id == id } } }

    /// Whether a call begun in this span is still under way.
    public func pending(since: TimeInterval, until: TimeInterval) -> Bool {
        lock.withLock { calls.contains { $0.open && $0.at >= since && $0.at <= until } }
    }

    /// The cost of the calls begun from `since` to `until`. Those and any older ones are forgotten; later ones stay.
    public func take(since: TimeInterval, until: TimeInterval, prices: [String: Any] = [:]) -> TaskCost {
        lock.withLock {
            var cost = TaskCost()
            for call in calls where call.at >= since && call.at <= until {
                cost.add(model: call.model, server: call.server, tokens: call.tokens, prices: prices)
            }
            calls.removeAll { $0.at <= until }
            return cost
        }
    }
}
