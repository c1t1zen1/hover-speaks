import Foundation

/// Speaks a sentence with the microphone open, to know whether Hover hears itself on these audio devices.
@MainActor public enum EchoTest {
    public enum Result: Equatable, Sendable {
        /// Hover does not hear itself: the user can talk over it.
        case passed
        /// It heard its own voice.
        case heardItself
        case failed(String)
    }
    public static func run() async -> Result { .failed("Not available") }
}
