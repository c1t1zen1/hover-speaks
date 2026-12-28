import Foundation
import simd
@testable import DiveKit

/// The mouth of the octopus.
func orbMouthChecks() {
    func run(_ mouth: inout OrbMouth, _ seconds: Double, _ mood: OrbMouth.Mood, voice: Float? = nil) {
        for _ in 0..<Int(seconds * 60) { mouth.tick(1 / 60, mood, voice: voice) }
    }
    /// How much of the head it covers, in thousandths, and how far down it goes.
    func size(_ mouth: OrbMouth, look: SIMD2<Float> = .zero) -> (area: Float, low: Float, tongue: Float) {
        var area: Float = 0, low: Float = 0, tongue: Float = 0
        for row in -100...100 {
            for column in -100...100 {
                let p = SIMD2(Float(column), Float(row)) / 100, at = mouth.cover(p.x, p.y, look: look, blur: 0.01)
                area += at.ink / 10
                if at.ink > 0.5 { low = min(low, p.y); tongue += at.color.x > 150 ? 0.1 : 0 }
            }
        }
        return (area, low, tongue)
    }
    var mouth = OrbMouth()
    run(&mouth, 1, .rest)
    let rest = size(mouth)
    check(rest.area > 15 && rest.area < 60 && rest.tongue == 0, "at rest a thin smile: \(rest)")

    run(&mouth, 0.2, .rest, voice: 1)
    let loud = size(mouth)
    check(loud.area > 2.5 * rest.area && loud.tongue > 10, "a loud word opens it, and shows its tongue: \(loud)")
    run(&mouth, 0.2, .rest, voice: 0.3)
    let soft = size(mouth)
    check(soft.area > rest.area && soft.area < 0.8 * loud.area, "a soft one opens it less: \(soft)")
    run(&mouth, 0.3, .rest, voice: 0)
    check(size(mouth).area < 1.2 * rest.area, "it closes between two words")
    run(&mouth, 0.2, .rest, voice: 1)
    run(&mouth, 0.5, .rest)
    check(abs(size(mouth).area - rest.area) < 1, "it smiles again when Hover has spoken")

    run(&mouth, 1, .happy)
    let happy = size(mouth)
    check(abs(happy.area - loud.area) < 6, "happy, it is as open as in the icon: \(happy) \(loud)")
    // The arms begin at −0.7. Its eyes look down at most to −1.
    check(happy.low > -0.74 && size(mouth, look: OrbMouth.look(0, -1)).low > -0.8, "wide open it stays on the head: \(happy.low)")
    run(&mouth, 1, .happy, voice: 0)
    check(size(mouth).area < 1.2 * rest.area, "what it says goes before what it feels")

    /// The line of a closed mouth: its height in the middle, from that of its corners.
    func bend(_ mouth: OrbMouth) -> Float {
        func height(_ x: Float) -> Float {
            let on = (-90...0).filter { mouth.cover(x, Float($0) / 100, look: .zero, blur: 0.01).ink > 0.5 }
            return on.isEmpty ? 0 : Float(on.reduce(0, +)) / Float(on.count) / 100
        }
        return height(0) - (height(0.14) + height(-0.14)) / 2
    }
    run(&mouth, 1, .rest)
    check(bend(mouth) < -0.02, "a smile: \(bend(mouth))")
    run(&mouth, 1, .sad)
    check(bend(mouth) > 0.02, "failed, its corners hang: \(bend(mouth))")

    // On screen a pixel is 1/26 of the head: the eyes, as tall as they get, and the mouth stay apart.
    for (mood, voice) in [(OrbMouth.Mood.rest, nil), (.asks, nil), (.happy, nil), (.rest, 1)] as [(OrbMouth.Mood, Float?)] {
        run(&mouth, 1, mood, voice: voice)
        var most: Float = 0
        for step in 0..<200 {
            let a = Float(step) / 200 * 2 * .pi
            most = max(most, mouth.cover(0.27 + 0.155 * cos(a), -0.04 + 0.27 * sin(a), look: .zero, blur: 1 / 26).ink)
        }
        check(most < 0.05, "\(mood), voice \(voice ?? 0): a gap between eyes and mouth: \(most)")
    }

    // With Reduce Motion it does not flap.
    var still = OrbMouth()
    still.tick(1 / 60, .rest, voice: 1, still: true)
    let held = size(still)
    still.tick(1 / 60, .rest, voice: 0, still: true)
    check(held.area > rest.area && size(still).area == held.area, "with Reduce Motion it is held a little open while Hover speaks")
    still.tick(1 / 60, .rest, voice: nil, still: true)
    check(abs(size(still).area - rest.area) < 1, "and closed at once after it")
}
