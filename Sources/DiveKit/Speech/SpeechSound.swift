import Foundation

/// The sound of one sentence as it comes from a voice (24 kHz mono PCM16, in pieces of any size). It begins with the first word, ends with the
/// same short pause whatever the voice, and has soft edges: a sentence follows the one before without a click.
public struct SpeechSound {
    static let rate = 24_000.0
    /// The pause after a sentence (s).
    static let pause = 0.15
    /// Below this, it is silence: about −54 dB.
    private static let floor: Int16 = 64
    private static let lead = 480, edge = 120

    private var odd: UInt8?
    private var pending: [Int16] = []
    /// Samples played so far.
    private var given = 0
    /// Something can be heard in it.
    public private(set) var audible = false

    public init() {}

    public static func seconds(_ sound: Data) -> TimeInterval { Double(sound.count / 2) / rate }

    /// The next piece → what can be played now.
    public mutating func add(_ piece: Data) -> Data {
        decode(piece)
        guard let loud = pending.lastIndex(where: Self.isLoud) else {
            // Silence before the first word is left out, silence after a word may be its end.
            if !audible { pending.removeFirst(max(0, pending.count - Self.lead)) }
            return Data()
        }
        if !audible, let first = pending.firstIndex(where: Self.isLoud) {
            audible = true
            let start = max(0, first - Self.lead)
            pending.removeFirst(start)
            return give(max(0, loud - start + 1 - Self.edge))
        }
        return give(max(0, loud + 1 - Self.edge))
    }

    /// The sentence is over → the rest of it.
    public mutating func end() -> Data {
        guard audible else { return Data() }
        let words = (pending.lastIndex(where: Self.isLoud) ?? -1) + 1
        if pending.count - words < Self.edge {
            for i in 0..<min(Self.edge, words) { pending[words - 1 - i] = Int16(Int(pending[words - 1 - i]) * i / Self.edge) }
            pending.removeLast(pending.count - words)
        }
        let length = words + Int(Self.pause * Self.rate)
        if pending.count > length { pending.removeLast(pending.count - length) }
        pending += [Int16](repeating: 0, count: length - pending.count)
        return give(pending.count)
    }

    private static func isLoud(_ sample: Int16) -> Bool { sample > floor || sample < -floor }

    private mutating func decode(_ piece: Data) {
        pending.reserveCapacity(pending.count + piece.count / 2 + 1)
        for byte in piece {
            if let low = odd {
                pending.append(Int16(bitPattern: UInt16(low) | UInt16(byte) << 8))
                odd = nil
            } else {
                odd = byte
            }
        }
    }

    private mutating func give(_ count: Int) -> Data {
        guard count > 0 else { return Data() }
        var out = Data(capacity: count * 2)
        for sample in pending.prefix(count) {
            let value = given < Self.edge ? Int16(Int(sample) * given / Self.edge) : sample
            given += 1
            out.append(UInt8(truncatingIfNeeded: value))
            out.append(UInt8(truncatingIfNeeded: value >> 8))
        }
        pending.removeFirst(count)
        return out
    }
}
