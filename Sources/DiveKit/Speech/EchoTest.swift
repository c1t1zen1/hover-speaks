import AVFoundation
import CoreAudio

/// Speaks a sentence with the microphone open, to know whether Hover hears itself on these audio devices.
@MainActor public enum EchoTest {
    public enum Result: Equatable, Sendable {
        /// Hover does not hear itself: the user can talk over it.
        case passed
        /// It heard its own voice.
        case heardItself
        case failed(String)
    }

    /// The test passed on the microphone and the loudspeaker in use now.
    public static var passedHere: Bool { Preferences.quietDevices.contains(devices) }

    /// Hover heard itself on these devices after all.
    static func forget() { Preferences.quietDevices.removeAll { $0 == devices } }

    /// Takes about ten seconds. The user stays quiet meanwhile.
    public static func run() async -> Result {
        let french = Phrases.french
        func failed(_ english: String, _ inFrench: String) -> Result { .failed(french ? inFrench : english) }
        guard VoiceIO.wantsEchoCancellation() else { return failed("Echo cancellation is turned off", "L’annulation d’écho est désactivée") }
        guard !VoiceIO.inUse else { return failed("Stop listening first (⌃H), then try again", "Arrêtez d’abord l’écoute (⌃H), puis réessayez") }
        // A test nobody can hear would pass.
        if let output = DefaultSoundOutput(), output.muted == true || output.level.map({ $0 < 20 }) == true {
            return failed("Turn the sound up, then try again", "Montez le son, puis réessayez")
        }
        forget()
        let voice = VoiceIO(), listener = Listener()
        voice.listensWhileSpeaking = true
        voice.onMicrophone = { listener.feed($0) }
        do { try await voice.start() } catch { return .failed("\(error)") }
        defer { voice.stop() }
        // The room first: what it holds before Hover speaks is not Hover.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard listener.peak > 0 else { return failed("The microphone gives no sound", "Le micro ne donne aucun son") }
        guard !listener.heard else { return failed("Someone is talking. Try again in a quiet moment", "Quelqu’un parle. Réessayez dans le calme") }
        let mouth = Mouth(voices: .real, loudspeaker: voice, echo: EchoGuard(always: { _ in false }, agrees: { _ in false }))
        mouth.say([french ? sentence.french : sentence.english], language: french ? "fr-FR" : "en-US", as: .question)
        var spoke = false
        for _ in 0..<400 where mouth.busy {  // 20 s at most
            spoke = spoke || mouth.speaking
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        mouth.stop()
        guard spoke, !Task.isCancelled else { return failed("The voice made no sound", "La voix n’a fait aucun son") }
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard voice.running, voice.echoCancellationActive else { return failed("The microphone stopped", "Le micro s’est arrêté") }
        guard !listener.heard else { return .heardItself }
        Preferences.quietDevices.append(devices)
        return .passed
    }

    private static let sentence = (
        english: "Hello, this is Hover. I am checking whether I hear myself while I speak. If I do not, you can talk over me.",
        french: "Bonjour, ici Hover. Je vérifie si je m’entends quand je parle. Si je ne m’entends pas, vous pourrez me couper la parole."
    )

    private static var devices: String { VoiceIO.microphoneID + " | " + (loudspeakerID ?? "none") }

    /// The sound output chosen in System Settings.
    private static var loudspeakerID: String? {
        func address(_ property: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: property, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        var device = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size), output = address(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &output, 0, nil, &size, &device) == noErr, device != 0 else { return nil }
        var name: Unmanaged<CFString>?, uid = address(kAudioDevicePropertyDeviceUID)
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &uid, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}

extension Preferences {
    /// The microphone and loudspeaker pairs where Hover did not hear itself (`EchoTest`).
    static var quietDevices: [String] {
        get { store.stringArray(forKey: "echoTest.passed") ?? [] }
        set { store.set(newValue, forKey: "echoTest.passed") }
    }
}

/// Listens as `Ears` does: whether a voice near enough to be the user's was heard.
private final class Listener: @unchecked Sendable {
    private let lock = NSLock()
    private var gate = VoiceGate(userLevel: Ears.storedLevel(VoiceIO.calibrationKey(VoiceIO.microphoneID, processed: true)))
    private let silero = SileroVAD.available ? SileroVAD() : nil
    private var started = false, loudest: Float = 0

    var heard: Bool { lock.withLock { started } }
    /// The loudest sample so far: nothing at all is a microphone that is off.
    var peak: Float { lock.withLock { loudest } }

    /// 16 kHz mono PCM16, on the audio thread.
    func feed(_ pcm: Data) {
        let samples = pcm.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count - 1, by: 2).map { Float(bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self)) / 32_768 }
        }
        let answers = silero?.feed(pcm) ?? []
        lock.withLock {
            loudest = samples.reduce(loudest) { max($0, abs($1)) }
            samples.withUnsafeBufferPointer { all in
                var fed = 0
                for (after, probability) in answers {
                    let cut = max(fed, Int(after * Double(all.count)))
                    if gate.feed(UnsafeBufferPointer(rebasing: all[fed..<cut]), rate: 16_000) == .start { started = true }
                    gate.speech = probability
                    fed = cut
                }
                if gate.feed(UnsafeBufferPointer(rebasing: all[fed...]), rate: 16_000) == .start { started = true }
            }
        }
    }
}
