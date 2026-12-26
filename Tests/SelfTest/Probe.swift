import AVFoundation
import Foundation

// TEMPORARY: what AVSpeechSynthesizer really does on a Mac. Removed before the merge.
final class ProbeDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    let name: String
    init(_ name: String) { self.name = name }
    func note(_ s: String) { print("PROBE \(name) delegate \(s) main=\(Thread.isMainThread) t=\(String(format: "%.3f", ProcessInfo.processInfo.systemUptime))") }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) { note("didStart") }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { note("didFinish") }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { note("didCancel") }
}

func probeNow() -> String { String(format: "%.3f", ProcessInfo.processInfo.systemUptime) }

func probeWrite(_ name: String, _ text: String, voice: AVSpeechSynthesisVoice?, rate: Float? = nil, stopAfter: Double? = nil, wait: Double = 12) async {
    let synth = AVSpeechSynthesizer(), delegate = ProbeDelegate(name)
    synth.delegate = delegate
    let u = AVSpeechUtterance(string: text)
    u.voice = voice
    if let rate { u.rate = rate }
    print("PROBE \(name) start t=\(probeNow()) voice=\(voice?.identifier ?? "nil") settings=\(voice?.audioFileSettings ?? [:])")
    let lock = NSLock()
    var count = 0, frames = 0, ended = false, peak: Float = 0
    synth.write(u) { buffer in
        lock.lock(); defer { lock.unlock() }
        count += 1
        guard let pcm = buffer as? AVAudioPCMBuffer else { print("PROBE \(name) other buffer \(buffer)"); return }
        if let c = pcm.floatChannelData { for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(c[0][i * pcm.stride])) } }
        if let c = pcm.int16ChannelData { for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(Float(c[0][i * pcm.stride]) / 32768)) } }
        frames += Int(pcm.frameLength)
        if count <= 2 || pcm.frameLength == 0 {
            print("PROBE \(name) buffer \(count) frames=\(pcm.frameLength) \(pcm.format) common=\(pcm.format.commonFormat.rawValue) il=\(pcm.format.isInterleaved) main=\(Thread.isMainThread) t=\(probeNow())")
        }
        if pcm.frameLength == 0 { ended = true }
    }
    let end = Date().addingTimeInterval(wait)
    var stopped = false
    let began = Date()
    while Date() < end {
        try? await Task.sleep(nanoseconds: 20_000_000)
        if let stopAfter, !stopped, Date().timeIntervalSince(began) > stopAfter {
            stopped = true
            print("PROBE \(name) stop -> \(synth.stopSpeaking(at: .immediate)) t=\(probeNow())")
        }
        if lock.withLock({ ended }) { try? await Task.sleep(nanoseconds: 300_000_000); break }
    }
    lock.withLock { print("PROBE \(name) over ended=\(ended) buffers=\(count) frames=\(frames) peak=\(peak) speaking=\(synth.isSpeaking) t=\(probeNow())") }
}

func speechProbe() async {
    print("PROBE begins t=\(probeNow())")
    let all = AVSpeechSynthesisVoice.speechVoices()
    print("PROBE voices \(all.count) rates \(AVSpeechUtteranceMinimumSpeechRate) \(AVSpeechUtteranceDefaultSpeechRate) \(AVSpeechUtteranceMaximumSpeechRate)")
    print("PROBE personal \(AVSpeechSynthesizer.personalVoiceAuthorizationStatus.rawValue)")
    for v in all where ["en", "fr", "ja"].contains(String(v.language.prefix(2))) {
        print("PROBE voice \(v.identifier) | \(v.name) | \(v.language) | q\(v.quality.rawValue) | novelty=\(v.voiceTraits.contains(.isNoveltyVoice)) personal=\(v.voiceTraits.contains(.isPersonalVoice)) traits=\(v.voiceTraits.rawValue)")
    }
    print("PROBE default en-US \(AVSpeechSynthesisVoice(language: "en-US")?.identifier ?? "nil") fr \(AVSpeechSynthesisVoice(language: "fr-FR")?.identifier ?? "nil") en \(AVSpeechSynthesisVoice(language: "en")?.identifier ?? "nil")")
    let en = AVSpeechSynthesisVoice(language: "en-US")
    await probeWrite("first", "Hello there. This is a test of the voice.", voice: en)
    await probeWrite("second", "Three meetings today.", voice: en)
    await probeWrite("fast", "Three meetings today.", voice: en, rate: 0.75)
    await probeWrite("slow", "Three meetings today.", voice: en, rate: 0.25)
    await probeWrite("french", "Bonjour, vous avez trois rendez-vous aujourd’hui.", voice: AVSpeechSynthesisVoice(language: "fr-FR"))
    await probeWrite("empty", " ", voice: en, wait: 3)
    await probeWrite("stopped", String(repeating: "This is a rather long sentence that goes on for a while. ", count: 20), voice: en, stopAfter: 0.1, wait: 4)
    if let odd = all.first(where: { $0.voiceTraits.contains(.isNoveltyVoice) }) { await probeWrite("novelty", "Hello.", voice: odd) }
    if let old = all.first(where: { $0.identifier.contains("eloquence") && $0.language == "en-US" }) { await probeWrite("eloquence", "Hello.", voice: old) }
    async let a: Void = probeWrite("parallelA", "The first of two sentences at the same time.", voice: en)
    async let b: Void = probeWrite("parallelB", "The second of two sentences at the same time.", voice: en)
    _ = await (a, b)
    print("PROBE audio devices t=\(probeNow())")
    print("PROBE input \(AVCaptureDevice.default(for: .audio)?.localizedName ?? "none") permission \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
    // A player of its own, as the Mouth would use it.
    print("PROBE engine t=\(probeNow())")
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    do {
        try engine.start()
        print("PROBE player output \(engine.outputNode.outputFormat(forBus: 0)) latency \(player.outputPresentationLatency) \(engine.outputNode.presentationLatency)")
        player.play()
        for n in 1...2 {
            let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 12_000)!
            b.frameLength = 12_000
            print("PROBE schedule \(n) t=\(probeNow())")
            player.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { print("PROBE played back \(n) type=\($0.rawValue) t=\(probeNow())") }
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        b.frameLength = 48_000
        player.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { print("PROBE stopped callback type=\($0.rawValue) t=\(probeNow())") }
        try? await Task.sleep(nanoseconds: 200_000_000)
        print("PROBE stop player t=\(probeNow())")
        player.stop()
        print("PROBE stopped t=\(probeNow())")
        try? await Task.sleep(nanoseconds: 200_000_000)
        engine.stop()
    } catch { print("PROBE player failed \(error)") }
}
