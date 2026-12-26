import Foundation

/// What Hover may run and read of MashMouth's: where it is, and whether it is complete. Nothing is written or downloaded.
struct LocalInstall: Equatable {
    /// The audio.cpp server. Nil: not installed, or not safe to run.
    var server: URL?
    var models: URL
    /// MashMouth's `engine.backend`: "auto" unless the user chose one.
    var backend = "auto"
    var eSpeak: ESpeak?
    /// The models that can speak now.
    var ready: [LocalModel] = []

    struct ESpeak: Equatable { let library: URL, data: URL }

    static let engineVersion = "v0.9.8"

    static let eSpeakLibraries = [
        "/opt/homebrew/lib/libespeak-ng.dylib", "/usr/local/lib/libespeak-ng.dylib", "/opt/local/lib/libespeak-ng.dylib",
    ]

    /// `safe`: whether no other user of this Mac can change that file.
    static func find(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userHome: URL = FileManager.default.homeDirectoryForCurrentUser,
        eSpeakLibraries: [String] = eSpeakLibraries,
        safe: (URL) -> Bool = { LocalSafety.safe($0) }
    ) -> LocalInstall {
        let home =
            environment["MASHMOUTH_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
            ?? userHome.appendingPathComponent("MashMouth", isDirectory: true)
        let settings = Settings(json: try? Data(contentsOf: home.appendingPathComponent("settings.json")))
        var install = LocalInstall(models: settings.models ?? home.appendingPathComponent("Models", isDirectory: true))
        install.backend = settings.backend
        let downloaded = home.appendingPathComponent("Engines/audiocpp/\(engineVersion)/audiocpp_server")
        install.server = [settings.server, downloaded].compactMap { $0 }.first {
            isFile($0) && FileManager.default.isExecutableFile(atPath: $0.path) && safe($0)
        }
        install.eSpeak = eSpeak(libraries: eSpeakLibraries, safe: safe)
        install.ready = LocalModel.all.filter { model in
            let folder = install.models.appendingPathComponent(model.folder, isDirectory: true)
            return (!model.needsESpeak || install.eSpeak != nil) && model.files.allSatisfy { isFile(folder.appendingPathComponent($0)) }
        }
        if install.server == nil { install.ready = [] }
        return install
    }

    /// The keys of MashMouth's settings.json that matter here. A damaged file means its defaults.
    struct Settings: Equatable {
        var models: URL?
        var server: URL?
        var backend = "auto"

        init(json: Data?) {
            guard let json, let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return }
            func absolute(_ value: Any?, folder: Bool) -> URL? {
                guard let path = value as? String, path.hasPrefix("/") else { return nil }
                return URL(fileURLWithPath: path, isDirectory: folder)
            }
            models = absolute(root["modelsDir"], folder: true)
            let engine = root["engine"] as? [String: Any]
            server = absolute(engine?["serverPath"], folder: false)
            if let chosen = engine?["backend"] as? String, !chosen.isEmpty { backend = chosen }
        }
    }

    /// eSpeak NG, which Kokoro needs: the places MashMouth looks in, in its order.
    static func eSpeak(libraries: [String], safe: (URL) -> Bool) -> ESpeak? {
        guard let library = libraries.map({ URL(fileURLWithPath: $0) }).first(where: isFile), safe(library) else { return nil }
        let near = library.deletingLastPathComponent()
        let data = [
            near.appendingPathComponent("espeak-ng-data"),
            near.deletingLastPathComponent().appendingPathComponent("share/espeak-ng-data"),
            near.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share/espeak-ng-data"),
            URL(fileURLWithPath: "/usr/share/espeak-ng-data"),
        ].first { isFile($0.appendingPathComponent("phontab")) }
        return data.map { ESpeak(library: library, data: $0) }
    }

    private static func isFile(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && !folder.boolValue
    }
}

/// Code is only run from places that no other user of this Mac can change.
enum LocalSafety {
    struct Facts: Equatable { let owner: Int, group: Int, mode: Int }

    /// The file and every folder above it, both as named and with links followed.
    static func safe(_ url: URL, user: Int = Int(getuid()), facts: (String) -> Facts? = LocalSafety.facts) -> Bool {
        let named = url.standardizedFileURL.path
        return [named, url.resolvingSymlinksInPath().path].allSatisfy { start in
            var path = start
            while true {
                guard let it = facts(path), allowed(it, user: user) else { return false }
                if path == "/" { return true }
                path = (path as NSString).deletingLastPathComponent
            }
        }
    }

    /// Owned by this user or the system, and writable by no one else. macOS's own groups for administrators (wheel, admin) may write:
    /// /Applications and Homebrew's folders are set up that way, and an administrator could change anything anyway.
    static func allowed(_ it: Facts, user: Int) -> Bool {
        (it.owner == user || it.owner == 0) && it.mode & 0o002 == 0 && (it.mode & 0o020 == 0 || it.group == 0 || it.group == 80)
    }

    static func facts(_ path: String) -> Facts? {
        guard let it = try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath),
            let owner = it[.ownerAccountID] as? NSNumber, let group = it[.groupOwnerAccountID] as? NSNumber,
            let mode = it[.posixPermissions] as? NSNumber
        else { return nil }
        return Facts(owner: owner.intValue, group: group.intValue, mode: mode.intValue)
    }
}
