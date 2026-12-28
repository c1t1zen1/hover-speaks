import Foundation
@testable import DiveKit

// The local voices: what of MashMouth's is used, what is sent to its engine, and what comes back.
func localVoiceChecks() {
    let files = FileManager.default
    let user = files.temporaryDirectory.appendingPathComponent("hover-voices-\(UUID().uuidString)", isDirectory: true)
    defer { try? files.removeItem(at: user) }
    func put(_ url: URL, _ text: String = "x") {
        try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    let home = user.appendingPathComponent("MashMouth")
    let server = home.appendingPathComponent("Engines/audiocpp/v0.9.8/audiocpp_server")
    let library = user.appendingPathComponent("brew/lib/libespeak-ng.dylib")
    func find(_ environment: [String: String] = [:], safe: (URL) -> Bool = { _ in true }) -> LocalInstall {
        LocalInstall.find(environment: environment, userHome: user, eSpeakLibraries: [library.path], safe: safe)
    }

    check(find().ready.isEmpty && find().server == nil, "no MashMouth: no local voice")
    for model in LocalModel.all {
        for file in model.files { put(home.appendingPathComponent("Models/\(model.folder)/\(file)")) }
    }
    check(find().ready.isEmpty, "models without the engine cannot speak")
    put(server)
    check(find().ready.map(\.id) == ["phonon-31m", "ming-3-tts"], "Kokoro is not offered without eSpeak NG: \(find().ready.map(\.id))")
    put(library)
    put(user.appendingPathComponent("brew/share/espeak-ng-data/phontab"))
    let all = find()
    check(all.ready.map(\.id) == ["phonon-31m", "kokoro-82m", "ming-3-tts"] && all.server?.path == server.path, "all three are ready")
    check(all.eSpeak?.data.path == user.appendingPathComponent("brew/share/espeak-ng-data").path, "eSpeak's data is found next to its library")
    check(find(safe: { $0.lastPathComponent != "audiocpp_server" }).server == nil, "a server others can change is not run")
    check(LocalModel.phonon.files.count == 16 && Set(LocalModel.phonon.files).count == 16, "Phonon has 16 files")
    check(LocalModel.kokoro.voices.count == 49 && LocalModel.phonon.voices.count == 14, "every voice of the catalogue")

    try? files.removeItem(at: home.appendingPathComponent("Models/phonon/QXNr0SvkukLB4wPq.safetensors"))
    check(!find().ready.contains(.phonon), "a model with a file missing is not complete")

    // A chosen models folder and engine, from MashMouth's settings.
    let elsewhere = user.appendingPathComponent("elsewhere")
    let mine = user.appendingPathComponent("mine/audiocpp_server")
    put(elsewhere.appendingPathComponent("ming3/ming-3.0-tts-0.5b-q8_0.gguf"))
    put(mine)
    put(
        home.appendingPathComponent("settings.json"),
        #"{"modelsDir":"\#(elsewhere.path)","theme":"dark","engine":{"serverPath":"\#(mine.path)","backend":"cpu"}}"#)
    let custom = find()
    check(custom.ready.map(\.id) == ["ming-3-tts"] && custom.server?.path == mine.path && custom.backend == "cpu", "the user's folders are used")
    check(find(safe: { $0.path != mine.path }).server?.path == server.path, "else the downloaded engine")
    check(find(["MASHMOUTH_HOME": elsewhere.path]).ready.isEmpty, "MASHMOUTH_HOME moves the home folder")
    let damaged = LocalInstall.Settings(json: Data("{".utf8))
    check(damaged == LocalInstall.Settings(json: nil) && damaged.backend == "auto", "a damaged settings file means the defaults")
    check(LocalInstall.Settings(json: Data(#"{"modelsDir":"here","engine":{"serverPath":null}}"#.utf8)).models == nil, "no relative folder")

    // Who may change what Hover runs.
    func facts(_ table: [String: LocalSafety.Facts]) -> (String) -> LocalSafety.Facts? {
        { table[$0] ?? LocalSafety.Facts(owner: 0, group: 0, mode: 0o755) }
    }
    let binary = URL(fileURLWithPath: "/opt/hover-test/bin/server")
    func safe(_ path: String, _ owner: Int, _ group: Int, _ mode: Int) -> Bool {
        LocalSafety.safe(binary, user: 501, facts: facts([path: .init(owner: owner, group: group, mode: mode)]))
    }
    check(safe(binary.path, 501, 20, 0o755) && safe("/opt/hover-test", 501, 80, 0o775), "the user's own files, and administrators' folders")
    check(!safe(binary.path, 501, 20, 0o757) && !safe("/opt/hover-test/bin", 0, 0, 0o1777), "a place anyone can write to")
    check(!safe("/opt/hover-test", 501, 20, 0o775) && !safe("/opt", 502, 20, 0o755), "another group may write, or another user owns it")
    check(!LocalSafety.safe(binary, user: 501, facts: { _ in nil }), "what cannot be looked at is not run")

    // Which voice speaks.
    let ready = LocalModel.all
    func pick(_ id: String?, _ language: String, _ models: [LocalModel] = LocalModel.all) -> String {
        LocalChoice.voice(id, language: language, ready: models).map { "\($0.model.id)/\($0.voice.id)" } ?? "none"
    }
    check(pick(nil, "en") == "phonon-31m/hugh" && pick(nil, "en-US") == "phonon-31m/harper", "Phonon first for English, of the asked region")
    check(pick(nil, "en", [.ming, .kokoro]) == "kokoro-82m/bm_george" && pick(nil, "en", [.ming]) == "ming-3-tts/uk_george", "then Kokoro, then Ming")
    check(pick(nil, "fr-FR") == "kokoro-82m/ff_siwis" && pick(nil, "pt_BR") == "kokoro-82m/pf_dora", "another language: the model that speaks it")
    check(pick(nil, "de") == "none" && pick(nil, "fr", [.phonon, .ming]) == "none", "no voice for the language")
    check(pick("ming-3-tts/us_emma", "en-GB") == "ming-3-tts/us_emma", "the chosen voice")
    check(pick("ming-3-tts/us_emma", "es") == "kokoro-82m/ef_dora", "a chosen English voice does not read Spanish")
    check(pick("com.apple.voice.compact", "en") == "phonon-31m/hugh", "another engine's voice: the best")

    let list = LocalChoice.list(ready, slow: ["ming-3-tts"])
    check(list.count == 67 && Set(list.map(\.id)).count == 67 && list.allSatisfy { $0.engine == .local }, "every voice has its own id")
    check(
        list.first { $0.id == "ming-3-tts/us_emma" }?.detail == "Ming 3.0 TTS, slower than real time on this Mac"
            && list.first { $0.id == "kokoro-82m/bf_emma" }?.detail == "Kokoro 82M", "a slow model says so")

    // What is sent.
    let models = URL(fileURLWithPath: "/m", isDirectory: true)
    func body(_ model: LocalModel, _ voice: String, _ speed: Double) -> NSDictionary {
        LocalRequest.body("Hello there.", model: model, voice: model.voices.first { $0.id == voice }!, speed: speed, models: models) as NSDictionary
    }
    let common: [String: Any] = ["model": "voice", "input": "Hello there.", "response_format": "wav"]
    func expect(_ more: [String: Any]) -> NSDictionary { common.merging(more) { $1 } as NSDictionary }
    check(
        body(.phonon, "hugh", 1.5) == expect(["seed": 7, "options": ["voice_embedding_file": "/m/phonon/YyKcxPG7iIgS3jsK.safetensors"]]),
        "Phonon: \(body(.phonon, "hugh", 1.5))")
    check(body(.kokoro, "bm_george", 1) == expect(["seed": 7, "voice": "bm_george", "language": "en-gb"]), "Kokoro at normal speed")
    check(body(.kokoro, "pf_dora", 1.257) == expect(["seed": 7, "voice": "pf_dora", "language": "pt-br", "speed": 1.26]), "Kokoro faster")
    check(body(.kokoro, "af_heart", 9)["speed"] as? Double == 2, "speed stays within 0.5 to 2")
    check(
        body(.ming, "us_emma", 1) == expect(["seed": 1895, "language": "en", "options": ["template_name": "ip", "voice_id": "US_Emma"]]),
        "Ming: \(body(.ming, "us_emma", 1))")

    var install = LocalInstall(models: models)
    install.eSpeak = .init(library: URL(fileURLWithPath: "/e/lib.dylib"), data: URL(fileURLWithPath: "/e/data"))
    func configuration(_ model: LocalModel, cores: Int = 12, fast: Int = 12) -> NSDictionary {
        LocalRequest.configuration(model: model, install: install, port: 5005, cores: cores, fastCores: fast, appleSilicon: true) as NSDictionary
    }
    func expected(_ entry: [String: Any], on backend: String, threads: Int = 8) -> NSDictionary {
        let fixed: [String: Any] = ["id": "voice", "task": "tts", "mode": "offline"]
        return [
            "host": "127.0.0.1", "port": 5005, "backend": backend, "threads": threads, "models": [fixed.merging(entry) { $1 }],
        ] as NSDictionary
    }
    check(configuration(.phonon) == expected(["family": "gradium_phonon", "path": "/m/phonon"], on: "cpu"), "Phonon loads from its folder")
    check(
        configuration(.ming, cores: 1) == expected(["family": "ming3_tts", "path": "/m/ming3/ming-3.0-tts-0.5b-q8_0.gguf"], on: "metal", threads: 2),
        "Ming loads from its file")
    check(
        configuration(.kokoro)
            == expected(
                [
                    "family": "kokoro_tts", "path": "/m/kokoro/kokoro-82m-bf16.gguf",
                    "session_options": ["espeak_library_path": "/e/lib.dylib", "espeak_data_path": "/e/data"],
                ], on: "cpu"), "Kokoro is told where eSpeak is")
    install.backend = "metal"
    check(configuration(.kokoro)["backend"] as? String == "metal", "the engine chosen in MashMouth is followed")
    install.backend = "auto"
    check(
        LocalRequest.backend("auto", model: .ming, appleSilicon: false) == "cpu"
            && LocalRequest.backend("vulkan", model: .kokoro, appleSilicon: true) == "vulkan", "backend")
    check(
        configuration(.kokoro, cores: 8, fast: 4)["threads"] as? Int == 4 && configuration(.ming, cores: 8, fast: 4)["threads"] as? Int == 8,
        "on the processor, no thread waits for a slow core")
    check((1...ProcessInfo.processInfo.activeProcessorCount).contains(LocalServer.fastCores), "fast cores: \(LocalServer.fastCores)")
    check(
        LocalRequest.arguments(configuration: URL(fileURLWithPath: "/t/c.json")) == ["--config", "/t/c.json", "--no-ui", "--idle-unload-ms", "600000"],
        "the server has no web page, and unloads when idle")

    localWAVChecks()
}

private func localWAVChecks() {
    func little(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
    func wav(kind: Int, channels: Int, rate: Int, bits: Int, data: [UInt8], extra: [UInt8] = [], size: Int? = nil) -> Data {
        var format = little(kind, 2) + little(channels, 2) + little(rate, 4) + little(rate * channels * bits / 8, 4)
        format += little(channels * bits / 8, 2) + little(bits, 2)
        if kind == 0xFFFE { format += little(22, 2) + little(bits, 2) + little(0, 4) + little(3, 2) + [UInt8](repeating: 0, count: 14) }
        var out = Array("RIFF".utf8) + little(0, 4) + Array("WAVE".utf8) + extra
        out += Array("fmt ".utf8) + little(format.count, 4) + format
        out += Array("data".utf8) + little(size ?? data.count, 4) + data
        return Data(out)
    }
    func read(_ data: Data) -> [Float] { LocalWAV.read(data)?.samples ?? [] }
    let odd = Array("LIST".utf8) + little(3, 4) + [1, 2, 3, 0]
    let mono = wav(kind: 1, channels: 1, rate: 24_000, bits: 16, data: little(16384, 2) + little(-32768, 2), extra: odd)
    check(read(mono) == [0.5, -1] && LocalWAV.read(mono)?.rate == 24_000, "PCM16, after a chunk of odd length")
    check(read(wav(kind: 1, channels: 2, rate: 44_100, bits: 16, data: little(16384, 2) + little(0, 2))) == [0.25], "stereo is mixed")
    check(read(wav(kind: 1, channels: 1, rate: 48_000, bits: 24, data: little(-4_194_304, 3))) == [-0.5], "PCM24")
    let float = little(Int(Float(0.25).bitPattern), 4)
    check(read(wav(kind: 3, channels: 1, rate: 22_050, bits: 32, data: float)) == [0.25], "32-bit float")
    check(read(wav(kind: 0xFFFE, channels: 1, rate: 24_000, bits: 32, data: float)) == [0.25], "the extensible format")
    check(read(wav(kind: 1, channels: 1, rate: 24_000, bits: 16, data: little(16384, 2), size: 0xFFFF_FFFF)) == [0.5], "an unknown length")
    check(LocalWAV.read(Data("{\"error\":1}".utf8)) == nil && LocalWAV.read(Data()) == nil, "not a WAV")
    check(LocalWAV.read(wav(kind: 1, channels: 1, rate: 24_000, bits: 16, data: [])) == nil, "no sound")
    check(LocalWAV.read(wav(kind: 7, channels: 1, rate: 8000, bits: 8, data: [1, 2])) == nil, "a format Hover does not read")
    check(LocalWAV.read(mono.prefix(30)) == nil, "cut short")

    func tone(_ hertz: Double, _ rate: Int) -> [Float] { (0..<rate / 10).map { Float(sin(2 * .pi * hertz * Double($0) / Double(rate))) } }
    func worst(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).dropFirst(100).dropLast(100).map { abs($0 - $1) }.max() ?? 9 }
    for rate in [16_000, 22_050, 44_100, 48_000] {
        let out = LocalWAV.resample(tone(440, rate), from: rate, to: 24_000)
        check(abs(out.count - 2400) <= 1 && worst(out, tone(440, 24_000)) < 0.01, "\(rate) Hz to 24 kHz keeps the tone and its length")
    }
    let high = LocalWAV.resample(tone(17_000, 48_000), from: 48_000, to: 24_000)
    check(high.dropFirst(100).dropLast(100).allSatisfy { abs($0) < 0.02 }, "what 24 kHz cannot hold is removed, not folded back")
    check(LocalWAV.resample([1, 2], from: 24_000, to: 24_000) == [1, 2], "nothing to do at 24 kHz")

    check(LocalWAV.pcm16([0, 1, -2, 0.5]) == Data([0, 0, 0xFF, 0x7F, 0x01, 0x80, 0x00, 0x40]), "PCM16 little endian, clipped")
    let pieces = LocalWAV.pieces(Data(count: 10_000))
    check(pieces.map(\.count) == [4800, 4800, 400], "sound in pieces of a tenth of a second")
}
