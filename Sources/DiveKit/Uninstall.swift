import Foundation

#if os(Windows)
    import CHoverWin
#endif

/// Deletes what Hover keeps on this Mac. macOS does not tell an app that it was dragged to the Trash, so this runs from
/// Hover → Uninstall Hover….
public enum Uninstall {
    /// What H's Hover leaves in a home folder. It shares the voice model, so any of these keeps the model.
    static let hTraces =
        ["Application Support/Hover", "Application Support/HoloPrime", "Logs/Hover", "Logs/HoloPrime"].map { "Library/" + $0 }
        + AppIdentity.hBundleIDs.flatMap { ["Library/Application Support/\($0)", "Library/Preferences/\($0).plist"] }

    /// Everything Hover Speaks writes outside its bundle, settings aside, and nothing of H's Hover. A preview build shares
    /// the folders named Hover Speaks and the voice model with the installed app: it leaves them.
    static func leftovers(home: URL, bundle: String) -> [URL] {
        #if os(Windows)
            // The installer removes the program itself.
            let paths = ["AppData/Local/\(bundle)"] + (bundle.hasSuffix(".preview") ? [] : ["AppData/Local/Hover"])
            return paths.map(home.appendingPathComponent)
        #else
            guard !AppIdentity.hBundleIDs.contains(bundle) else { return [] }
            var paths = [
                "Library/Application Support/\(bundle)", "Library/Caches/\(bundle)", "Library/HTTPStorages/\(bundle)",
                "Library/HTTPStorages/\(bundle).binarycookies", "Library/Saved Application State/\(bundle).savedState",
            ]
            if !bundle.hasSuffix(".preview") {
                paths += ["Library/Application Support/\(AppIdentity.name)", "Library/Logs/\(AppIdentity.name)"]
                if !hTraces.contains(where: { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) }) {
                    paths += [".cache/parakeet", ".cache/parakeet.download"]
                }
            }
            return paths.map(home.appendingPathComponent)
        #endif
    }

    /// Returns what could not be deleted.
    static func erase(home: URL, bundle: String) -> [URL] {
        leftovers(home: home, bundle: bundle).filter {
            do { try FileManager.default.removeItem(at: $0) } catch CocoaError.fileNoSuchFile { return false } catch { return true }
            return false
        }
    }

    /// Deletes the files, then the settings. Hover must quit right after: it would write some again.
    public static func erase(bundle: String) -> [URL] {
        guard !bundle.isEmpty, !AppIdentity.hBundleIDs.contains(bundle) else { return [] }
        let left = erase(home: .homeDirectory, bundle: bundle)
        #if os(Windows)
            hv_sandbox_forget()
        #endif
        Preferences.store.removePersistentDomain(forName: bundle)
        CFPreferencesAppSynchronize(bundle as CFString)
        return left
    }
}
