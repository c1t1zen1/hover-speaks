import Foundation

/// The decisions about the user's own model server: which addresses may be used, when H may take over, what an error says and how a
/// one-word answer is read. No settings and no network here, so that all of it is tested.

/// The model server a client talks to, as the settings were when it was made: a running task finishes on the server it began with.
public struct ModelServer: Sendable, Equatable {
    /// The user's own server (…/v1). Nil: H's.
    public var base: URL?
    /// The model chosen in the settings, if any.
    public var model: String?
    /// The user allowed H to answer when their server does not. That sends the screen to H.
    public var fallbackToH: Bool
    /// How long their server may take before its first words.
    public var timeout: TimeInterval

    /// The time a server gets when the user set none (`ownServerTimeout`): a large model on a laptop can take minutes to load and
    /// to read its first screen.
    public static let patience: TimeInterval = 300

    public init(base: URL? = nil, model: String? = nil, fallbackToH: Bool = false, timeout: TimeInterval = Self.patience) {
        self.base = base
        self.model = model
        self.fallbackToH = fallbackToH
        self.timeout = timeout
    }

    public var isOwn: Bool { base != nil }

    /// Their server is on this Mac and H may not stand in for it: nothing leaves the Mac (`LocalOnly`).
    public var staysHere: Bool { !fallbackToH && base.map(LocalOnly.isLoopback) == true }

    /// Whether a client of this server may open a connection to `url`. A task finishes on the server it began with, so its
    /// client asks this, not the settings.
    func allows(_ url: URL?) -> Bool { !staysHere || url.map(LocalOnly.isLoopback) == true }

    /// The time limit of a short check. `onH`: what H gets, unchanged. The user's server gets a quarter of its own limit (75 s
    /// by default): it may run on a small machine, one request at a time.
    public func limit(_ onH: TimeInterval) -> TimeInterval { isOwn ? max(onH, min(max(timeout / 4, 10), timeout)) : onH }

    /// Whether a request that failed on the user's server may go to H.
    public func mayUseH(hasHKey: Bool, status: Int?) -> Bool {
        guard isOwn, fallbackToH, hasHKey else { return false }
        guard let status else { return true }  // it did not answer at all
        return status >= 500 || status == 404
    }

    /// The address the user means: what Hover saved, else the environment's. `source` "h" (chosen on the Model page) sets
    /// the environment's aside, never an address written in the settings afterwards.
    public static func saved(address: String?, source: String?, environment: String?) -> String? {
        if let address, !address.trimmingCharacters(in: .whitespaces).isEmpty { return address }
        return source == "h" ? nil : environment
    }
}

public enum ServerAddress {
    /// Stands for an address that could not be read: its requests fail and say so, instead of going to H.
    public static let invalid = URL(string: "invalid://address")!

    public static func isH(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "hcompany.ai" || host.hasSuffix(".hcompany.ai")
    }

    /// This Mac or a private network. Anything not clearly so is taken to be public.
    public static func isNear(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return false }
        host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") {  // IPv6: loopback, unique local (fc00::/7), link local (fe80::/10)
            if host == "::1" { return true }
            let first = host.prefix { $0 != ":" }
            guard first.count == 4, let group = UInt16(first, radix: 16) else { return false }
            return group & 0xFE00 == 0xFC00 || group & 0xFFC0 == 0xFE80
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = parts.compactMap { part in part.allSatisfy(\.isNumber) && (part == "0" || !part.hasPrefix("0")) ? UInt8(part) : nil }
        if parts.count == 4, bytes.count == 4 {
            switch (bytes[0], bytes[1]) {
            case (127, _), (10, _), (192, 168), (169, 254), (0, 0): return true
            case (172, 16...31), (100, 64...127): return true  // the second one: Tailscale and other carrier-grade ranges
            default: return false
            }
        }
        if host == "localhost" || [".localhost", ".local", ".lan", ".home.arpa", ".internal"].contains(where: host.hasSuffix) { return true }
        // A bare machine name. Not a number in disguise ("134744072", "0x08080808"), which reaches a public address.
        return parts.count == 1 && host.first?.isLetter == true && !host.hasPrefix("0x")
    }

    /// Why nothing may be sent to this address, or nil when it may.
    public static func problem(_ url: URL) -> ServerProblem? {
        let scheme = url.scheme?.lowercased()
        guard scheme == "http" || scheme == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil else { return .badAddress }
        return scheme == "https" || isNear(url) ? nil : .insecure
    }

    /// What a user typed, as a base address: no spaces or closing slash. Nil: not an address.
    public static func parse(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
        guard let url = URL(string: trimmed), problem(url) != .badAddress else { return nil }
        return url
    }

    /// Scheme, host and port: what a key belongs to.
    public static func origin(_ url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        return "\(scheme)://\(url.host?.lowercased() ?? ""):\(url.port ?? (scheme == "https" ? 443 : 80))"
    }

    /// "127.0.0.1:8080", as sentences name a server.
    public static func name(_ url: URL) -> String {
        guard let host = url.host else { return "that address" }
        let shown = host.contains(":") ? "[\(host)]" : host
        return url.port.map { "\(shown):\($0)" } ?? shown
    }

    /// Asked of a server: a tool by choice on this Mac or network (its parser reads the model's own format), required elsewhere.
    public static func toolChoice(_ url: URL) -> String { isNear(url) ? "auto" : "required" }
}

public enum ServerProblem: Sendable, Equatable {
    case silent, late(seconds: Int), refusedKey, missing, serverError(Int), refused(Int, String), insecure, blockedHTTP, badAddress

    public static func of(status: Int, message: String) -> ServerProblem {
        switch status {
        case 401, 403: .refusedKey
        case 404: .missing
        case 500...: .serverError(status)
        default: .refused(status, String(message.prefix(160)))
        }
    }

    public func sentence(_ url: URL) -> String {
        let server = "Your model server at \(ServerAddress.name(url))"
        return switch self {
        case .silent: "\(server) did not answer."
        case .late(let seconds): "\(server) did not answer within \(seconds) seconds."
        case .refusedKey: "\(server) refused the key."
        case .missing: "\(server) does not have this model or address (404)."
        case .serverError(let status): "\(server) had an error (\(status))."
        case .refused(let status, let message): "\(server) refused the request (\(status)): \(message)"
        case .insecure: "\(server) uses http. Hover only does that on this Mac or your network: use https."
        case .blockedHTTP: OwnServer.blockedHTTP
        case .badAddress: "Your model server’s address is not valid. Check it in Settings, Model."
        }
    }
}

/// Keys of the user's servers, each sent to the server it was entered for and no other.
public enum OwnKeys {
    static func all(_ stored: String?) -> [String: String] {
        stored.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String] } ?? [:]
    }

    /// The stored text after a change; nil when no key is left.
    public static func updated(_ stored: String?, origin: String, key: String?) -> String? {
        var keys = all(stored)
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        keys[origin] = trimmed.isEmpty ? nil : trimmed
        guard !keys.isEmpty, let data = try? JSONSerialization.data(withJSONObject: keys, options: .sortedKeys) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The key for `url`: the one saved for it, else `HOLO_BASE_KEY` when `url` is the server it was written for (the one of
    /// `HOLO_BASE_URL`, else the one in the settings; with neither, a model's own endpoint).
    public static func key(for url: URL, stored: String?, environment: String?, environmentURL: URL?, configured: URL?) -> String? {
        let origin = ServerAddress.origin(url)
        if let key = all(stored)[origin] { return key }
        if let meant = environmentURL ?? configured, ServerAddress.origin(meant) != origin { return nil }
        return environment
    }
}

/// What Hover learned about a server, so that it finds out once.
public struct ServerFacts: Sendable, Equatable {
    /// It gives token probabilities. Nil: not asked yet.
    public var logprobs: Bool?
    /// It refuses `chat_template_kwargs`.
    public var noTemplateKwargs = false
    /// It wants `max_completion_tokens` instead of `max_tokens`.
    public var maxCompletionTokens = false
    /// The scale in which its model clicks, as the test picture showed it.
    public var clicks = ClickScale.grid

    public init(_ stored: [String: Bool] = [:]) {
        logprobs = stored["logprobs"]
        noTemplateKwargs = stored["noTemplateKwargs"] ?? false
        maxCompletionTokens = stored["maxCompletionTokens"] ?? false
        clicks = stored["pixelClicks"] == true ? .pixels : stored["unitClicks"] == true ? .unit : .grid
    }

    public var stored: [String: Bool] {
        var out = [
            "noTemplateKwargs": noTemplateKwargs, "maxCompletionTokens": maxCompletionTokens, "pixelClicks": clicks == .pixels,
            "unitClicks": clicks == .unit,
        ]
        out["logprobs"] = logprobs
        return out
    }

    public func apply(to body: inout [String: Any]) {
        if noTemplateKwargs { body["chat_template_kwargs"] = nil }
        if maxCompletionTokens, let max = body.removeValue(forKey: "max_tokens") { body["max_completion_tokens"] = max }
    }
}

/// A one-word answer, read strictly: anything more than the word is no answer.
public enum WordAnswer {
    public static func content(_ data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choice = (json?["choices"] as? [[String: Any]])?.first
        return (choice?["message"] as? [String: Any])?["content"] as? String
    }

    static func word(_ text: String) -> String {
        var text = text
        while let open = text.range(of: "<think>"), let close = text.range(of: "</think>", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t\r.,!:;\"'*`()[]“”‘’«»"))
    }

    public static func yesNo(_ text: String) -> Bool? {
        switch word(text).lowercased() {
        case "yes": true
        case "no": false
        default: nil
        }
    }

    public static func letter(_ text: String, among letters: [String]) -> String? {
        let said = word(text).uppercased()
        return letters.contains(said) ? said : nil
    }
}
