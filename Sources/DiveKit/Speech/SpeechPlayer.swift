import AVFoundation

/// Hover's loudspeaker while no microphone is open: an audio engine of its own, which lets go of the device a few seconds after the last sound.
final class SpeechPlayer: SpeechOutput, @unchecked Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SpeechSound.rate, channels: 1, interleaved: false)!

    /// Everything below belongs to this queue: starting an engine takes a moment, and the task must not wait for it.
    private let queue = DispatchQueue(label: "hover.speech", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var player = AVAudioPlayerNode()
    private var observer: NSObjectProtocol?
    /// Counts what was played: the engine stops when nothing came after the last piece.
    private var last = 0

    /// 24 kHz mono PCM16 as the engine takes it.
    static func buffer(_ sound: Data) -> AVAudioPCMBuffer? {
        let frames = sound.count / 2
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)), let out = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        sound.withUnsafeBytes { bytes in
            for i in 0..<frames { out[i] = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32_768 }
        }
        return buffer
    }

    func play(_ sound: Data, heard: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard let buffer = Self.buffer(sound), open() else { return heard(false) }
            last += 1
            let mine = last
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                heard(true)
                self?.queue.asyncAfter(deadline: .now() + 5) { if self?.last == mine { self?.close() } }
            }
            if !player.isPlaying { player.play() }
        }
    }

    func flush() { queue.async { [self] in if engine != nil { player.stop() } } }

    private func open() -> Bool {
        if engine?.isRunning == true { return true }
        close()
        let engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: Self.format)
        do { try engine.start() } catch { return false }
        self.engine = engine
        // Headphones came or went: what was playing is dropped, the next sentence goes to the new device.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async { if self?.engine === engine, !engine.isRunning { self?.close() } }
        }
        return true
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let engine else { return }
        player.stop()
        engine.stop()
        self.engine = nil
    }
}
