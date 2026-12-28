import DiveKit
import Foundation

/// --voices ["TEXT"] [--locale fr-FR]: for each of the two ways to an Apple voice, how soon it gives sound and how much. Nothing is played.
@MainActor func runVoices(option: (String) -> String?) async {
    let text = option("voices").flatMap { $0.hasPrefix("--") ? nil : $0 } ?? "Hi, I am Hover. This is how I sound."
    let language = option("locale") ?? "en-US"
    print("\(await AppleVoices.shared.voices().count) Apple voices")
    print("write: \(await timed { AppleVoices.write(text, language: language) })")
    print("say:   \(await timed { AppleVoices.say(text, language: language) })")
}

/// Reads one sentence to its end, or for 30 s: a synthesizer that gives nothing may never say that it is done.
@MainActor private func timed(_ sound: @escaping @Sendable () -> AsyncThrowingStream<Data, Error>) async -> String {
    let reading = Task.detached {
        let start = ProcessInfo.processInfo.systemUptime
        var speech = SpeechSound(), first: TimeInterval?, length: TimeInterval = 0
        do {
            for try await piece in sound() {
                length += SpeechSound.seconds(speech.add(piece))
                if first == nil, speech.audible { first = ProcessInfo.processInfo.systemUptime - start }
            }
        } catch {
            return "\(error)"
        }
        length += SpeechSound.seconds(speech.end())
        guard let first else { return Task.isCancelled ? "no sound after 30 s" : "no sound" }
        let ending = Task.isCancelled ? ", and not over after 30 s" : ""
        return String(format: "first sound after %.2f s, %.2f s of sound", first, length) + ending
    }
    let limit = Task {
        if (try? await Task.sleep(nanoseconds: 30_000_000_000)) != nil { reading.cancel() }
    }
    defer { limit.cancel() }
    return await reading.value
}
