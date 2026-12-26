import Foundation
@testable import DiveKit

/// Hover Speaks keeps to its own name, and says when H's Hover would hear the same shortcut.
func identityChecks() {
    check(!AppIdentity.hBundleIDs.contains(AppIdentity.bundleID), "not H's bundle identifier")
    check(!["hover", "holoprime"].contains(AppIdentity.scheme), "not H's links")
    check(AppIdentity.shortcutNotice(running: ["com.apple.finder", AppIdentity.bundleID], talkTaken: false) == nil, "alone: nothing to say")
    for id in AppIdentity.hBundleIDs {
        check(AppIdentity.shortcutNotice(running: [id], talkTaken: false)?.detail.contains("⌃H") == true, "\(id) is open: ⌃H reaches both")
    }
    check(AppIdentity.shortcutNotice(running: [], talkTaken: true)?.text.contains("⌃H") == true, "a refused shortcut is said")
}
