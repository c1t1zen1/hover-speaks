import Foundation

/// The voice models Hover can use of those MashMouth downloads, and their voices. Copied from MashMouth's catalogue (catalog/models.json).
/// Only these three: they are faster than real time, and their licences allow this use.
struct LocalModel: Sendable, Equatable {
    let id: String
    let name: String
    /// audio.cpp's name for this kind of model.
    let family: String
    /// The model's folder inside MashMouth's models folder.
    let folder: String
    /// Every file the model needs. The first holds the weights.
    let files: [String]
    let seed: Int
    /// Fixed `language` field of every request, if the model has one.
    let language: String?
    let supportsSpeed: Bool
    let needsESpeak: Bool
    /// Small enough for the processor, which gives the first sound in well under a second whatever else the Mac does. The graphics chip is
    /// faster while it is free, and takes ten to twenty times as long while another app keeps it busy.
    let small: Bool
    let voices: [LocalVoice]

    /// In the order Hover prefers them.
    static let all = [phonon, kokoro, ming]

    static let phonon = LocalModel(
        id: "phonon-31m", name: "Phonon 31M", family: "gradium_phonon", folder: "phonon",
        files: ["phonon-31m-en-q8_0.gguf", "default-voice.safetensors"] + phononVoices.map(\.file),
        seed: 7, language: nil, supportsSpeed: false, needsESpeak: false,
        small: true, voices: phononVoices.map { LocalVoice(id: $0.id, name: $0.name, language: $0.language, select: .embedding($0.file)) })

    private static let phononVoices: [(id: String, name: String, language: String, file: String)] = [
        ("hugh", "Hugh", "en-GB", "YyKcxPG7iIgS3jsK.safetensors"),
        ("harper", "Harper", "en-US", "4SZHfMpw-p46Ywgs.safetensors"),
        ("imogen", "Imogen", "en-GB", "gDT1nz7Ie36ZhL-C.safetensors"),
        ("edwin", "Edwin", "en-GB", "zUCxzrOrugTSis03.safetensors"),
        ("miles", "Miles", "en-US", "d9XCyhjo4JhkHF1d.safetensors"),
        ("zoey", "Zoey", "en-US", "NbpkqMVS3CJeq2j8.safetensors"),
        ("alfie", "Alfie", "en-GB", "X6NceqF285Gr04gb.safetensors"),
        ("freya", "Freya", "en-GB", "GgfEkEJtxZR7gnpy.safetensors"),
        ("easton", "Easton", "en-US", "LMDIYE0Oa377Qh6Z.safetensors"),
        ("marlowe", "Marlowe", "en-US", "Bla6SbVMczYnOhfK.safetensors"),
        ("russell", "Russell", "en-US", "_6Aslh2DxfmnRLmP.safetensors"),
        ("old-mortlake", "Old Mortlake", "en", "lX3LavMNdlIbgEHH.safetensors"),
        ("captain-silas-blackwater", "Captain Silas", "en", "xPDpsV3F592srkjA.safetensors"),
        ("fairy-godmother", "Fairy Godmother", "en", "QXNr0SvkukLB4wPq.safetensors"),
    ]

    static let kokoro = LocalModel(
        id: "kokoro-82m", name: "Kokoro 82M", family: "kokoro_tts", folder: "kokoro", files: ["kokoro-82m-bf16.gguf"],
        seed: 7, language: nil, supportsSpeed: true, needsESpeak: true, small: true, voices: kokoroVoices)

    /// A voice's first letter is its accent: that gives the language the engine is told.
    private static let kokoroVoices: [LocalVoice] = [
        "bm_george", "af_heart", "bf_emma", "am_michael", "af_bella", "bm_fable", "af_nicole", "am_fenrir", "am_puck", "bf_isabella", "bf_alice",
        "bf_lily", "bm_daniel", "bm_lewis", "af_alloy", "af_aoede", "af_jessica", "af_kore", "af_nova", "af_river", "af_sarah", "af_sky",
        "am_adam", "am_echo", "am_eric", "am_liam", "am_onyx", "am_santa", "ef_dora", "em_alex", "em_santa", "ff_siwis", "hf_alpha", "hf_beta",
        "hm_omega", "hm_psi", "if_sara", "im_nicola", "pf_dora", "pm_alex", "pm_santa", "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi",
        "zm_yunjian", "zm_yunxi", "zm_yunxia", "zm_yunyang",
    ].map { id in
        let codes: [Character: String] = ["a": "en-us", "b": "en-gb", "e": "es", "f": "fr", "h": "hi", "i": "it", "p": "pt-br", "z": "zh"]
        let code = codes[id.first!]!
        let parts = code.split(separator: "-")
        let tag = parts.count == 2 ? "\(parts[0])-\(parts[1].uppercased())" : code
        return LocalVoice(id: id, name: String(id.dropFirst(3)).capitalized, language: tag, select: .named(code))
    }

    /// Only the built-in voices: MashMouth's other Ming voices copy clips that live inside its app.
    /// All four are English, so Hover offers Ming for English only, as MashMouth does.
    static let ming = LocalModel(
        id: "ming-3-tts", name: "Ming 3.0 TTS", family: "ming3_tts", folder: "ming3", files: ["ming-3.0-tts-0.5b-q8_0.gguf"],
        seed: 1895, language: "en", supportsSpeed: false, needsESpeak: false, small: false,
        voices: [
            LocalVoice(id: "uk_george", name: "George", language: "en-GB", select: .template("UK_George")),
            LocalVoice(id: "uk_charlotte", name: "Charlotte", language: "en-GB", select: .template("UK_Charlotte")),
            LocalVoice(id: "us_james", name: "James", language: "en-US", select: .template("US_James")),
            LocalVoice(id: "us_emma", name: "Emma", language: "en-US", select: .template("US_Emma")),
        ])
}

struct LocalVoice: Sendable, Equatable {
    /// How a request names this voice.
    enum Select: Sendable, Equatable {
        /// Phonon: a file in the model's folder.
        case embedding(String)
        /// Kokoro: its id, and the language code of its accent.
        case named(String)
        /// Ming: one of its own voices.
        case template(String)
    }

    let id: String
    let name: String
    let language: String
    let select: Select
}

/// Which voice speaks, of the models that are ready.
enum LocalChoice {
    /// "en-US" and "en_GB" are both "en".
    static func base(_ language: String) -> String {
        String(language.lowercased().prefix { $0 != "-" && $0 != "_" })
    }

    /// `id` ("model/voice") if it is ready and speaks `language`. Else the first ready model that speaks it, with a voice of the same region
    /// where there is one. Nil: no local voice speaks this language.
    static func voice(_ id: String?, language: String, ready: [LocalModel]) -> (model: LocalModel, voice: LocalVoice)? {
        let wanted = base(language)
        let models = LocalModel.all.filter { ready.contains($0) }
        for model in models {
            for voice in model.voices where "\(model.id)/\(voice.id)" == id && base(voice.language) == wanted { return (model, voice) }
        }
        let tag = language.lowercased().replacingOccurrences(of: "_", with: "-")
        for model in models {
            let speaking = model.voices.filter { base($0.language) == wanted }
            // A plain "en" asks for no region: Phonon's character voices have none, and are not the default.
            let near = tag == wanted ? nil : speaking.first { $0.language.lowercased() == tag }
            if let voice = near ?? speaking.first { return (model, voice) }
        }
        return nil
    }

    static func list(_ ready: [LocalModel], slow: Set<String>) -> [SpeechVoice] {
        LocalModel.all.filter { ready.contains($0) }.flatMap { model in
            let detail = slow.contains(model.id) ? "\(model.name), slower than real time on this Mac" : model.name
            return model.voices.map {
                SpeechVoice(engine: .local, id: "\(model.id)/\($0.id)", name: $0.name, language: $0.language, detail: detail)
            }
        }
    }
}
