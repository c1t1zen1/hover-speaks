import Foundation

/// What Hover sends to the audio.cpp server: its configuration and one request per sentence, both as MashMouth makes them.
enum LocalRequest {
    /// The server is told to free the model after this long, and Hover ends it then too.
    static let idle: TimeInterval = 600

    /// What runs the model: the choice made in MashMouth, else the processor for a small model and the graphics chip for a large one.
    static func backend(_ chosen: String, model: LocalModel, appleSilicon: Bool) -> String {
        chosen == "auto" || chosen.isEmpty ? (appleSilicon && !model.small ? "metal" : "cpu") : chosen
    }

    /// `fastCores`: those of `cores` that are not the slow, saving ones. On the processor every thread waits for the slowest.
    static func configuration(model: LocalModel, install: LocalInstall, port: Int, cores: Int, fastCores: Int, appleSilicon: Bool) -> [String: Any] {
        let folder = install.models.appendingPathComponent(model.folder, isDirectory: true)
        // Some models load from their folder because a default voice sits beside the weights.
        let path = model.files.count > 1 ? folder.path : folder.appendingPathComponent(model.files[0]).path
        var entry: [String: Any] = ["id": "voice", "family": model.family, "path": path, "task": "tts", "mode": "offline"]
        if model.needsESpeak, let found = install.eSpeak {
            entry["session_options"] = ["espeak_library_path": found.library.path, "espeak_data_path": found.data.path]
        }
        let backend = backend(install.backend, model: model, appleSilicon: appleSilicon)
        return [
            "host": "127.0.0.1", "port": port, "backend": backend,
            "threads": min(8, max(2, backend == "cpu" ? fastCores : cores)), "models": [entry],
        ]
    }

    static func arguments(configuration: URL) -> [String] {
        ["--config", configuration.path, "--no-ui", "--idle-unload-ms", String(Int(idle) * 1000)]
    }

    /// The body of `POST /v1/audio/speech`. Speed is sent only to a model that has it, and only when it is not normal.
    static func body(_ sentence: String, model: LocalModel, voice: LocalVoice, speed: Double, models: URL) -> [String: Any] {
        var body: [String: Any] = ["model": "voice", "input": sentence, "response_format": "wav", "seed": model.seed]
        if let language = model.language { body["language"] = language }
        switch voice.select {
        case .embedding(let file):
            body["options"] = ["voice_embedding_file": models.appendingPathComponent(model.folder).appendingPathComponent(file).path]
        case .named(let language):
            body["voice"] = voice.id
            body["language"] = language
        case .template(let name):
            body["options"] = ["template_name": "ip", "voice_id": name]
        }
        let speed = speed.isFinite ? min(2, max(0.5, speed)) : 1
        if model.supportsSpeed, abs(speed - 1) > 0.01 { body["speed"] = (speed * 100).rounded() / 100 }
        return body
    }
}
