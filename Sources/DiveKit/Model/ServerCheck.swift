import Foundation

/// Asks a model server whether Hover can work with it, before it is saved.
public enum ServerCheck {
    public enum Result: Equatable, Sendable {
        /// It answered, with the models it serves.
        case ready(models: [String])
        /// The key is wrong or missing.
        case refused
        case unreachable
        case failed(String)
    }
    public static func run(base: URL, key: String?, model: String?) async -> Result { .failed("Not available") }
}
