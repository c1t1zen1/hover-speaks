import Foundation
@testable import DiveKit

/// How far the octopus opens its mouth for what Hover says.
@MainActor func speechLipsChecks() async {
    /// A tone of that loudness, as a voice gives it: 24 kHz mono PCM16.
    func tone(_ loudness: Double, _ seconds: Double) -> Data {
        var out = Data()
        for i in 0..<Int(seconds * SpeechSound.rate) {
            let sample = Int16(loudness * 32_000 * sin(Double(i) * 0.06))
            withUnsafeBytes(of: sample.littleEndian) { out.append(contentsOf: $0) }
        }
        return out
    }
    var lips = SpeechLips()
    check(lips.open(at: 10) == 0, "closed when nothing was said")

    lips.play(tone(0.3, 0.2) + tone(0, 0.2) + tone(0.3, 0.2), at: 10)
    check(lips.open(at: 9.9) == 0, "closed before the sound is heard")
    check(lips.open(at: 10.1) > 0.7, "open on a loud sound: \(lips.open(at: 10.1))")
    check(lips.open(at: 10.3) == 0, "closed in a pause")
    check(lips.open(at: 10.5) > 0.7 && lips.open(at: 10.7) == 0, "open again after it, closed at the end")

    // Voices are not equally loud, and each must open the mouth.
    lips = SpeechLips()
    lips.play(tone(0.04, 0.2) + tone(0.012, 0.2), at: 10)
    let loud = lips.open(at: 10.1), soft = lips.open(at: 10.3)
    check(loud > 0.7, "a quiet voice opens it as far: \(loud)")
    check(soft > 0.1 && soft < loud - 0.2, "a soft sound opens it less: \(soft) of \(loud)")

    // One piece right after the other, however late the player began.
    lips = SpeechLips()
    lips.play(tone(0.3, 0.1), at: 10)
    lips.play(tone(0, 0.2), at: 10.1)
    lips.play(tone(0.3, 0.1), at: 10.3)
    lips.heard(at: 10.25)  // the first piece should have been over at 10.1
    check(lips.open(at: 10.35) == 0 && lips.open(at: 10.5) > 0.7, "a player that began late: the mouth waits for it")

    lips.clear()
    check(lips.open(at: 10.5) == 0, "closed at once when Hover is silenced")
    lips.heard(at: 11)
    lips.play(tone(0.3, 0.1), at: 12)
    check(lips.open(at: 12.05) > 0.7, "what was dropped does not delay what comes next")

    // Through the mouth itself.
    let t = SilentMouth()
    check(t.mouth.open == nil, "no mouth to move while Hover says nothing")
    t.apple.answer("Hello there.", .sound(0.3))
    t.mouth.say(["Hello there."], language: "en-US", as: .answer)
    check(await t.sound(), "it speaks")
    var widest: Float = 0
    let end = Date().addingTimeInterval(0.25)
    while Date() < end { widest = max(widest, t.mouth.open ?? 0); try? await Task.sleep(nanoseconds: 5_000_000) }
    check(widest > 0.5, "the mouth opens while it speaks: \(widest)")
    t.mouth.stop()
    check(t.mouth.open == nil, "and is let go when it is silenced")
}
