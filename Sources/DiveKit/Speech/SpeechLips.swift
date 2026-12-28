import Foundation

/// How far a mouth is open for what Hover says: how loud its voice is at the moment it is heard. For the octopus.
struct SpeechLips {
    /// One value for so many samples: 20 ms.
    private static let step = 480
    /// Below this, a voice only breathes. And a voice is never taken for softer than `soft`: its noise would open the mouth.
    private static let silence: Float = 0.003, soft: Float = 0.02

    private struct Piece {
        let from: TimeInterval, until: TimeInterval
        let open: [Float]
        var heard = false
    }
    private var pieces: [Piece] = []
    /// The loudest it was a moment ago: voices are not equally loud, and each opens the mouth as far.
    private var loudest: Float = 0
    /// How long after its time a piece is heard: the player starts, headphones take a moment.
    private var late: TimeInterval = 0

    /// `sound` (24 kHz mono PCM16) should be heard from `start` on.
    mutating func play(_ sound: Data, at start: TimeInterval) {
        pieces.removeAll { $0.heard && $0.until + late < start - 1 }
        let count = sound.count / 2
        guard count > 0 else { return }
        var levels: [Float] = []
        sound.withUnsafeBytes { bytes in
            for first in stride(from: 0, to: count, by: Self.step) {
                let last = min(count, first + Self.step)
                var sum: Float = 0
                for i in first..<last {
                    let sample = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32_768
                    sum += sample * sample
                }
                levels.append((sum / Float(last - first)).squareRoot())
            }
        }
        // First the loudest, then what each is of it: the first sound of a piece is not always its loudest.
        loudest = max(Self.soft, levels.max() ?? 0, loudest * pow(0.998, Float(levels.count)))
        let open = levels.map { $0 < Self.silence ? 0 : min(1, $0 / (0.85 * loudest)) }
        pieces.append(Piece(from: start, until: start + SpeechSound.seconds(sound), open: open))
    }

    /// The next piece was played to its end.
    mutating func heard(at now: TimeInterval) {
        guard let next = pieces.firstIndex(where: { !$0.heard }) else { return }
        pieces[next].heard = true
        late = min(0.6, max(0, now - pieces[next].until))
    }

    /// Silence, now.
    mutating func clear() { (pieces, late) = ([], 0) }

    /// 0 closed, 1 as far as it goes.
    func open(at now: TimeInterval) -> Float {
        let time = now - late
        guard let piece = pieces.last(where: { $0.from <= time && time < $0.until }) else { return 0 }
        return piece.open[min(piece.open.count - 1, Int((time - piece.from) * SpeechSound.rate) / Self.step)]
    }
}
