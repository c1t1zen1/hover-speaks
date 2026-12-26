import AVFoundation

/// The voices of this Mac.
public final class AppleVoices: SpeechEngine, @unchecked Sendable {
    public static let shared = AppleVoices()

    /// The user's own voice needs their permission, which Hover does not ask for. The joke voices are no help.
    private static func usable() -> [AVSpeechSynthesisVoice] {
        let personal = AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .authorized
        return AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.voiceTraits.contains(.isNoveltyVoice) && (personal || !$0.voiceTraits.contains(.isPersonalVoice))
        }
    }

    public func voices() async -> [SpeechVoice] {
        Self.usable().map { voice in
            let detail =
                if voice.voiceTraits.contains(.isPersonalVoice) {
                    "Personal Voice"
                } else {
                    switch voice.quality {
                    case .premium: "Premium"
                    case .enhanced: "Enhanced"
                    default: ""
                    }
                }
            return SpeechVoice(engine: .apple, id: voice.identifier, name: voice.name, language: voice.language, detail: detail)
        }
    }

    private static func voice(_ id: String?, for language: String) -> AVSpeechSynthesisVoice? {
        let usable = usable()
        if let id, let chosen = usable.first(where: { $0.identifier == id }) { return chosen }
        let usual = AVSpeechSynthesisVoice(language: language)?.identifier
        // A Personal Voice reads only when the user chose it.
        let best = VoiceChoice.best(
            of: usable.filter { !$0.voiceTraits.contains(.isPersonalVoice) }.map {
                VoiceChoice(id: $0.identifier, language: $0.language, quality: $0.quality.rawValue, usual: $0.identifier == usual)
            }, for: language)
        return best.flatMap(AVSpeechSynthesisVoice.init(identifier:))
    }

    /// Apple's scale for the speed of a voice, which is not the user's: 1 is normal, 0.5…2.
    static func rate(_ speed: Double) -> Float {
        let normal = AVSpeechUtteranceDefaultSpeechRate
        let rate = speed >= 1 ? normal + Float(speed - 1) * normal * 0.4 : normal * Float(speed)
        return min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate, rate))
    }

    public func sound(_ sentence: String, language: String, voice: String?, speed: Double) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { stream in
            let work = Synthesis(stream)
            stream.onTermination = { _ in work.stop() }  // also keeps it until the end
            Synthesis.queue.async {
                guard let voice = Self.voice(voice, for: language) else { return stream.finish(throwing: SpeechFailure.noVoice(language)) }
                let utterance = AVSpeechUtterance(string: sentence)
                utterance.voice = voice
                utterance.rate = Self.rate(speed)
                utterance.prefersAssistiveTechnologySettings = false
                work.start(utterance)
            }
        }
    }
}

/// One sentence on its way out of Apple's synthesizer. Its calls come on threads of its own.
private final class Synthesis: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    /// The synthesizer is made, asked and stopped here. When macOS does not answer, this queue waits, and not the app.
    static let queue = DispatchQueue(label: "hover.speech.apple", qos: .userInitiated)
    private var synthesizer: AVSpeechSynthesizer?
    private let stream: AsyncThrowingStream<Data, Error>.Continuation
    private let lock = NSLock()
    private var converter = SpeechConverter()
    private var over = false

    init(_ stream: AsyncThrowingStream<Data, Error>.Continuation) { self.stream = stream }

    func start(_ utterance: AVSpeechUtterance) {
        guard !lock.withLock({ over }) else { return }
        let synthesizer = AVSpeechSynthesizer()
        self.synthesizer = synthesizer
        synthesizer.delegate = self
        synthesizer.write(utterance) { [weak self] in self?.take($0) }
    }

    private func take(_ buffer: AVAudioBuffer) {
        guard let sound = buffer as? AVAudioPCMBuffer else { return }
        // An empty buffer is the end. Where it does not come, the delegate says it.
        guard sound.frameLength > 0 else { return end() }
        let pcm: Data? = lock.withLock { over ? Data() : converter.add(sound) }
        guard let pcm else { return finish(SpeechFailure.engine("The voice's sound cannot be read: \(sound.format)")) }
        if !pcm.isEmpty { stream.yield(pcm) }
    }

    private func end() {
        let rest = lock.withLock { over ? Data() : converter.end() }
        if !rest.isEmpty { stream.yield(rest) }
        finish(nil)
    }

    /// Ends the stream, which calls `stop`: never with the lock.
    private func finish(_ error: Error?) {
        let isFirst = lock.withLock {
            defer { over = true }
            return !over
        }
        if isFirst { stream.finish(throwing: error) }
    }

    /// The listener is done with it, or gone.
    func stop() {
        lock.withLock { over = true }
        // Not from one of the synthesizer's own calls, which this can be. It is let go here too.
        Self.queue.async { [self] in
            if synthesizer?.isSpeaking == true { synthesizer?.stopSpeaking(at: .immediate) }
            synthesizer = nil
        }
    }

    // The last buffers can still be on their way.
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.end() }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { end() }
}

/// Any PCM a voice may give (whole or decimal samples, any rate) → 24 kHz mono PCM16. Of two channels, the first.
struct SpeechConverter {
    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: SpeechSound.rate, channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?

    /// Nil: this sound cannot be converted.
    mutating func add(_ buffer: AVAudioPCMBuffer) -> Data? {
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: Self.format) }
        return convert(buffer)
    }

    /// What the conversion still held.
    mutating func end() -> Data {
        defer { converter = nil }
        return convert(nil) ?? Data()
    }

    private func convert(_ buffer: AVAudioPCMBuffer?) -> Data? {
        guard let converter else { return nil }
        let frames = Double(buffer?.frameLength ?? 0) * SpeechSound.rate / converter.inputFormat.sampleRate
        var out = Data(), left = buffer
        while let piece = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(frames) + 1_024) {
            var error: NSError?
            let status = converter.convert(to: piece, error: &error) { _, given in
                defer { left = nil }
                given.pointee = left != nil ? .haveData : buffer == nil ? .endOfStream : .noDataNow
                return left
            }
            if status == .error { return nil }
            if piece.frameLength > 0, let samples = piece.int16ChannelData?[0] { out.append(Data(bytes: samples, count: Int(piece.frameLength) * 2)) }
            if status != .haveData || piece.frameLength == 0 { break }
        }
        return out
    }
}
