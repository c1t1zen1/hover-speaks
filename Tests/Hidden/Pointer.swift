import AppKit
@testable import DiveKit

/// Hover's hand on the pointer, in each of its looks: it shows, it draws its frames, and it goes. Nothing moves the mouse.
/// The first is what everybody has. Its frames once read the images of another look, which were not there, and Hover crashed.
@MainActor func pointerLooks() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    func pump(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let e = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) { app.sendEvent(e) }
        }
    }
    let screen = CGDisplayBounds(CGMainDisplayID()), store = UserDefaults.standard
    let before = ["glassLook", "agentPointer"].map { ($0, store.object(forKey: $0)) }
    defer { for (key, value) in before { store.set(value, forKey: key) } }
    for (name, glass, pointer) in [("ring", false, "halo"), ("arrow", false, "arrow"), ("glass", true, "halo")] {
        store.set(glass, forKey: "glassLook"); store.set(pointer, forKey: "agentPointer")
        let others = app.windows, hand = Companion()
        var panel: NSWindow? { app.windows.first { !others.contains($0) } }
        hand.say("Click · New Game")
        hand.point(at: CGPoint(x: screen.midX, y: screen.midY))
        pump(0.3)
        hand.press(at: CGPoint(x: screen.midX + 60, y: screen.midY))
        pump(0.5)
        check(panel?.isVisible == true, "the pointer shows: \(name)")
        hand.finish()
        pump(2)
        check(panel?.isVisible != true, "and goes: \(name)")
        hand.mark(CGPoint(x: screen.midX, y: screen.midY))
        pump(0.3)
        check(panel?.isVisible == true, "the place that waits for a yes shows: \(name)")
        hand.finish()
        pump(2)
    }
}
