import Foundation

/// The server's answer, a WAV file, as the sound `SpeechEngine` gives: 24 kHz mono PCM16.
enum LocalWAV {
    struct Sound: Equatable {
        /// Mono, -1…1.
        var samples: [Float]
        var rate: Int
    }

    static let rate = 24_000

    /// PCM of 16, 24 or 32 bits, or 32-bit float; any rate; several channels are mixed into one. Nil: not such a file, or no sound in it.
    static func read(_ data: Data) -> Sound? {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ count: Int) -> Int { (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
        func name(_ at: Int) -> String { String(decoding: bytes[at..<(at + 4)], as: UTF8.self) }
        guard bytes.count >= 12, name(0) == "RIFF", name(8) == "WAVE" else { return nil }
        var format: (kind: Int, channels: Int, rate: Int, bits: Int)?
        var at = 12
        while at + 8 <= bytes.count {
            let id = name(at), size = number(at + 4, 4), start = at + 8
            // A writer that did not know the length leaves a size past the end.
            let length = min(size, bytes.count - start)
            if id == "fmt ", length >= 16 {
                var kind = number(start, 2)
                if kind == 0xFFFE, length >= 26 { kind = number(start + 24, 2) }
                format = (kind, number(start + 2, 2), number(start + 4, 4), number(start + 14, 2))
            } else if id == "data" {
                guard let format, (1...16).contains(format.channels), (1000...384_000).contains(format.rate),
                    (format.kind == 1 && [16, 24, 32].contains(format.bits)) || (format.kind == 3 && format.bits == 32)
                else { return nil }
                let width = format.bits / 8, frame = width * format.channels
                let samples = (0..<(length / frame)).map { index in
                    var sum: Float = 0
                    for channel in 0..<format.channels {
                        let raw = number(start + index * frame + channel * width, width)
                        if format.kind == 3 {
                            let value = Float(bitPattern: UInt32(raw))
                            sum += value.isFinite ? value : 0
                        } else {
                            // The top bit is the sign.
                            let signed = raw >= 1 << (format.bits - 1) ? raw - (1 << format.bits) : raw
                            sum += Float(signed) / Float(1 << (format.bits - 1))
                        }
                    }
                    return sum / Float(format.channels)
                }
                return samples.isEmpty ? nil : Sound(samples: samples, rate: format.rate)
            }
            at = start + size + size % 2
        }
        return nil
    }

    /// Windowed-sinc resampling. Going down it also removes what the lower rate cannot hold, so it does not come back as noise.
    static func resample(_ samples: [Float], from: Int, to: Int) -> [Float] {
        guard from != to, from > 0, to > 0, !samples.isEmpty else { return samples }
        let step = Double(from) / Double(to)
        let cutoff = min(1, Double(to) / Double(from))
        let reach = 16 / cutoff
        return (0..<Int(Double(samples.count) / step)).map { index in
            let centre = Double(index) * step
            var sum = 0.0, weights = 0.0
            for near in max(0, Int((centre - reach).rounded(.up)))...min(samples.count - 1, Int(centre + reach)) {
                let distance = Double(near) - centre
                let x = Double.pi * distance * cutoff
                let weight = (x == 0 ? 1 : sin(x) / x) * (0.5 + 0.5 * cos(Double.pi * distance / reach))
                sum += Double(samples[near]) * weight
                weights += weight
            }
            return weights == 0 ? 0 : Float(sum / weights)
        }
    }

    static func pcm16(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let value = UInt16(bitPattern: Int16((max(-1, min(1, sample)) * 32767).rounded()))
            data.append(UInt8(value & 0xFF))
            data.append(UInt8(value >> 8))
        }
        return data
    }

    /// A tenth of a second each.
    static func pieces(_ pcm: Data, size: Int = rate / 10 * 2) -> [Data] {
        stride(from: 0, to: pcm.count, by: size).map { pcm.subdata(in: $0..<min($0 + size, pcm.count)) }
    }
}
