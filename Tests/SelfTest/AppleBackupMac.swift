import Foundation
@testable import DiveKit

// A real sentence through the voices of this Mac, kept as data: nothing is played.

/// What `work` gives, or nil after `seconds`: a Mac that does not answer must not hang the suite.
private func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
    let (results, tell) = AsyncStream.makeStream(of: T?.self)
    let task = Task.detached { tell.yield(await work()) }
    let limit = Task.detached {
        if (try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))) != nil { tell.yield(nil) }
    }
    defer {
        task.cancel()
        limit.cancel()
    }
    for await result in results { return result }
    return nil
}

/// Whether the first sound of a sentence comes within 40 s, and how long it took or why not.
private func listen(to sound: @escaping @Sendable () -> AsyncThrowingStream<Data, Error>) async -> (heard: Bool, how: String) {
    let start = Date()
    let answer = await within(40) { () -> (Bool, String) in
        var speech = SpeechSound()
        do {
            for try await piece in sound() {
                _ = speech.add(piece)
                if speech.audible { return (true, String(format: "after %.1f s", Date().timeIntervalSince(start))) }
            }
            return (false, "it ended without sound")
        } catch {
            return (false, "\(error)")
        }
    }
    return answer ?? (false, "nothing within 40 s")
}

func appleBackupChecks() async {
    guard let voices = await within(30, { await AppleVoices.shared.voices() }) else { return check(false, "the voices of this Mac are listed") }
    guard voices.contains(where: { $0.language.hasPrefix("en") }) else {
        return print("No English voice on this Mac: the ways to an Apple voice are not tried")
    }
    let sentence = "This is a test."
    let either = await listen { AppleVoices.shared.sound(sentence, language: "en-US", voice: nil, speed: 1) }
    let way = AppleVoices.shared.readBySay ? "say" : "the synthesizer"
    check(either.heard, "an Apple voice gives sound: \(either.how)")
    if either.heard { print("Apple voice: sound from \(way) \(either.how)") }
    let said = await listen { AppleVoices.say(sentence, language: "en-US") }
    check(said.heard, "and say alone does too: \(said.how)")
    if said.heard { print("say alone: sound \(said.how)") }
}
