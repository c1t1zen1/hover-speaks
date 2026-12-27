import Foundation

/// An OpenAI-compatible server the user runs Hover on instead of H's. Hover then calls H only if the user allows it
/// (`ModelServer.fallbackToH`). On this Mac and without that leave, it also turns `LocalOnly` on.
/// The settings are those of the Model page (`ModelServer`, `ServerCheck`), which also tests the server before it is used.
public enum OwnServer {

    /// Where what Hover sends would go, told from the address alone.
    public enum Place: Equatable, Sendable {
        case thisMac
        case elsewhere(host: String, encrypted: Bool)
    }

    public static func place(_ url: URL) -> Place {
        LocalOnly.isLoopback(url) ? .thisMac : .elsewhere(host: url.host ?? "", encrypted: url.scheme?.lowercased() == "https")
    }

    /// The address as people type or copy it ("localhost:1234", "http://0.0.0.0:8000/v1/chat/completions") → the base URL
    /// of the server. Nil when it is no address, or one of H's.
    public static func address(_ text: String) -> URL? {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if !typed.contains("://") { typed = "http://" + typed }
        guard var parts = URLComponents(string: typed), ["http", "https"].contains(parts.scheme?.lowercased()), let host = parts.host, !host.isEmpty,
            parts.user == nil, parts.password == nil
        else { return nil }
        parts.query = nil
        parts.fragment = nil
        if host == "0.0.0.0" { parts.host = "127.0.0.1" }  // what a server that listens everywhere prints
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        for end in ["/chat/completions", "/models"] where path.hasSuffix(end) { path.removeLast(end.count) }
        parts.path = path.isEmpty ? "/v1" : path
        return parts.url.flatMap { HoloModels.url($0.absoluteString) }
    }

    /// The server in use; nil: H's.
    public static var current: URL? { ModelServer.current.base }

    public enum Answer: Equatable, Sendable {
        case models([String])
        case failed(String)
    }

    /// macOS refuses http to a domain name. An IP address, localhost and a `.local` name pass.
    static let blockedHTTP = "macOS blocks http to a domain name. Use https, or the server’s IP address."
    static func isBlockedHTTP(_ error: Error) -> Bool { (error as? URLError)?.code == .appTransportSecurityRequiresSecureConnection }

    /// Asks the server for its models. Nothing is sent but the key, if there is one.
    public static func models(at url: URL, key: String) async -> Answer {
        let session = LocalOnly.session(.ephemeral, for: url)
        defer { session.finishTasksAndInvalidate() }
        return await models(at: url, key: key) { try await session.data(for: $0) }
    }

    static func models(at url: URL, key: String, send: (URLRequest) async throws -> (Data, URLResponse)) async -> Answer {
        var request = URLRequest(url: url.appendingPathComponent("models"), timeoutInterval: 10)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) } catch {
            return .failed(isBlockedHTTP(error) ? blockedHTTP : "No server answers at this address. Is it running?")
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: break
        case 401, 403: return .failed("The server refused the key.")
        case let code: return .failed("The server answered \(code) instead of listing its models.")
        }
        let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]]
        let ids = (list ?? []).compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        return ids.isEmpty ? .failed("The server answered, but it lists no model.") : .models(ids)
    }

    /// The model to start with: a Holo if the server has one.
    public static func preferred(among models: [String]) -> String? {
        models.first { $0.lowercased().contains("holo") } ?? models.first
    }

    /// From now on Hover runs on this server. Its key goes to it alone (`OwnKeys`). False when the key could not be saved.
    @discardableResult
    public static func use(_ url: URL, key: String, model: String) -> Bool {
        guard key.isEmpty || Credentials.setOwnKey(key, for: url) else { return false }
        Preferences.baseURL = url.absoluteString
        Preferences.model = model
        Preferences.modelSource = ServerAddress.isNear(url) ? "local" : "provider"
        return true
    }

    /// Back to H. `modelSource` also sets aside an address in the environment or `.env.holo`.
    public static func leave() {
        Preferences.baseURL = nil
        Preferences.model = nil
        Preferences.modelSource = "h"
    }
}

/// While Hover runs on a model server on this Mac, and H may not stand in for it, nothing it sends itself leaves the Mac: no call to H, no cloud voice, no address
/// read by a tool, no update check of its own. Everything that opens a connection asks here first (`Tests/SelfTest/LocalOnly.swift`
/// lists those files). It says nothing of the websites and apps Hover operates for the user, which stay online as usual,
/// nor of what the user's server does with a request.
public enum LocalOnly {
    public static var on: Bool { ModelServer.current.staysHere }

    public struct Refused: LocalizedError {
        public var errorDescription: String? { "Not sent: Hover is set to keep everything on this Mac." }
    }

    /// Whether Hover may open a connection to this address now.
    public static func allows(_ url: URL?) -> Bool { !on || url.map(isLoopback) == true }

    public static func require(_ url: URL?) throws { if !allows(url) { throw Refused() } }

    /// This Mac and nothing else. A name that only looks like it ("127.0.0.1.example.com") is another machine.
    public static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        if host == "localhost" || host == "::1" { return true }
        var address = in_addr()
        return inet_pton(AF_INET, host, &address) == 1 && UInt32(bigEndian: address.s_addr) >> 24 == 127
    }

    /// A session for this address. To this Mac, it goes straight there: neither a proxy of the network settings nor a
    /// redirection can take the request elsewhere.
    static func session(_ configuration: URLSessionConfiguration, for url: URL) -> URLSession {
        guard isLoopback(url) else { return URLSession(configuration: configuration) }
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration, delegate: StaysHere(), delegateQueue: nil)
    }

    private final class StaysHere: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(request.url.map(isLoopback) == true ? request : nil)
        }
    }
}
