import Foundation

/// Who this app is, so that it can sit beside H's Hover without touching anything of it. Hover Speaks is an independent
/// fork of H's Hover. scripts/build.sh writes the same name, bundle identifier and link scheme into the app.
public enum AppIdentity {
    public static let name = "Hover Speaks"
    public static let bundleID = "com.c1t1zen.hoverspeaks"
    /// The only links the app answers. H's Hover keeps `hover://` and `holoprime://`.
    public static let scheme = "hoverspeaks"
    /// H's Hover, installed or built from H's source. Its files are never deleted, moved or read here.
    public static let hBundleIDs = ["io.holodive.agent", "io.holodive.agent.preview"]

    /// What to tell the user once when a shortcut may not do what they expect, or nil. macOS gives a shortcut that two apps
    /// registered to both without an error, so an open Hover is the sign to look for.
    /// - Parameters:
    ///   - running: bundle identifiers of the apps that are open
    ///   - talkTaken: macOS refused ⌃H
    public static func shortcutNotice(running: [String], talkTaken: Bool) -> (text: String, detail: String)? {
        if running.contains(where: hBundleIDs.contains) { return ("H’s Hover is also open", "⌃H reaches both. Quit one of them.") }
        return talkTaken ? ("⌃H is taken by another app", "Use ⌃⌥V to talk") : nil
    }
}
