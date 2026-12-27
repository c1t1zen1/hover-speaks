import AppKit
import DiveKit
import SwiftUI

/// Owns the setup / settings window (one window, two modes).
@MainActor final class SetupWindowController: NSObject, NSWindowDelegate {
    static let shared = SetupWindowController()
    let model = SetupModel()
    private var window: NSWindow?

    func showOnboarding(page: SetupModel.Page? = nil) {
        model.mode = .onboarding
        if let page { model.page = page }
        present()
    }

    func showSettings(tab: SetupModel.Tab = .permissions) {
        model.mode = .settings
        model.tab = tab
        present()
    }

    func close() { window?.close() }

    /// Hover was opened while it runs: the setup comes back where it was left. False when nothing is missing.
    func resume() -> Bool {
        guard SetupModel.needsSetup else { return false }
        if window?.isVisible == true { present() } else { showOnboarding() }
        return true
    }

    private func present() {
        model.refreshPermissions()
        model.refreshKeys()
        model.startPolling()
        let window = self.window ?? makeWindow()
        self.window = window
        window.title = model.mode == .settings ? "Hover Settings" : "Welcome to Hover"
        if !window.isVisible { window.center() }
        // macOS can refuse to bring an app forward: with Terminal's Secure Keyboard Entry on, Hover opened from Terminal
        // stayed behind it. The window goes above the others by itself, and is a normal one once Hover is active.
        if !NSApp.isActive { window.level = .floating }
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func becameActive() { window?.level = .normal }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SetupRoot.size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        let host = NSHostingView(rootView: Themed { SetupRoot(model: self.model) })
        host.safeAreaRegions = []  // the page draws under the transparent title bar, as in the snapshots
        host.frame = NSRect(origin: .zero, size: SetupRoot.size)
        window.contentView = host
        return window
    }

    func windowWillClose(_ notification: Notification) {
        model.leaveVault()
        model.voice.stopSample()
        model.stopPolling()
        DragHelper.shared.close()
    }
}

/// Renders every page to PNG (light and dark) for design review, without showing anything on screen:
/// `Hover --snapshot-setup DIR`.
@MainActor enum SetupSnapshot {
    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let model = SetupModel()
        model.states = [.accessibility: .granted, .screen: .notAsked, .microphone: .notAsked]
        model.asked = [.screen]
        model.stopPolling()
        var shots: [(String, () -> Void)] = []
        for page in SetupModel.Page.allCases {
            shots.append(
                (
                    "onboarding-\(page)",
                    {
                        model.mode = .onboarding; model.page = page
                    }
                ))
        }
        for (name, state) in [("absent", .absent), ("downloading", .downloading(0.42)), ("preparing", .preparing), ("ready", .ready)]
            as [(String, SetupModel.LocalVoice)]
        {
            shots.append(
                (
                    "onboarding-speech-\(name)",
                    {
                        model.mode = .onboarding; model.page = .speech; model.localVoice = state
                    }
                ))
        }
        shots.append(
            (
                "onboarding-speech-local-only",
                {
                    model.mode = .onboarding; model.page = .speech; model.localVoice = .absent
                    model.ownServer = URL(string: "http://127.0.0.1:8000/v1")
                }
            ))
        shots.append(
            (
                "onboarding-own-server-in-use-h-shown",
                {
                    model.page = .vault; model.select(.h)
                }
            ))
        shots.append(
            (
                "settings-vault-own-server",
                {
                    model.mode = .settings; model.tab = .vault
                }
            ))
        shots.append(
            (
                "onboarding-h-signed-out",
                {
                    model.mode = .onboarding; model.ownServer = nil; model.inVault = [:]; model.elsewhere = [:]
                }
            ))
        // Advanced shows the menu of a running Hover; Voice and Model are rendered below.
        for tab in SetupModel.Tab.allCases where ![.advanced, .voice, .model].contains(tab) {
            shots.append(
                (
                    "settings-\(tab)",
                    {
                        model.mode = .settings; model.tab = tab
                    }
                ))
        }
        // The agent's pointer at four moments of its loop (drifting, gliding, pressing, leaving).
        for t in [1.0, 3.7, 4.4, 5.3] {
            shots.append(
                (
                    "welcome-cursor-\(t)",
                    {
                        model.mode = .onboarding; model.page = .welcome; WelcomePage.cursorTime = t
                    }
                ))
        }
        for (name, setup) in shots {
            setup()
            for (scheme, palette) in [("light", SetupTheme.light), ("dark", SetupTheme.dark)] {
                let view = SetupRoot(model: model).environment(\.palette, palette)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                    let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:])
                else { continue }
                try? png.write(to: dir.appendingPathComponent("\(name)-\(scheme).png"))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))  // the page that goes away resets its choices: not those of the next shot
        }
        renderScrollingPages(model, to: dir)
        // The drag helper on its own (the first render of it can miss its images: rendered twice).
        for (scheme, palette) in [("light", SetupTheme.light), ("dark", SetupTheme.dark), ("light", SetupTheme.light)] {
            let renderer = ImageRenderer(content: DragHelperView(kind: .accessibility, close: {}, snapshot: true).environment(\.palette, palette))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                let png = rep.representation(using: .png, properties: [:])
            {
                try? png.write(to: dir.appendingPathComponent("drag-helper-\(scheme).png"))
            }
        }
    }

    /// The Voice and Model pages scroll and hold switches and a slider, which `ImageRenderer` cannot draw: a hosting view
    /// draws them instead. The voices are made up.
    private static func renderScrollingPages(_ model: SetupModel, to dir: URL) {
        model.mode = .settings
        model.voice.frozen = true
        model.voice.loaded = true
        let basic = [
            SpeechVoice(engine: .apple, id: "com.apple.voice.compact.en-US.Samantha", name: "Samantha", language: "en-US"),
            SpeechVoice(engine: .apple, id: "com.apple.voice.compact.en-GB.Daniel", name: "Daniel", language: "en-GB"),
        ]
        let full =
            [SpeechVoice(engine: .apple, id: "com.apple.voice.premium.en-US.Ava", name: "Ava", language: "en-US", detail: "Premium")] + basic
            + [SpeechVoice(engine: .local, id: "kokoro-82m/heart", name: "heart", language: "en", detail: "kokoro-82m")]
        let shots: [(String, [SpeechVoice], VoiceSettings.Echo)] = [("", full, .untested), ("-basic", basic, .heardItself), ("-none", [], .passed)]
        for (name, voices, echo) in shots {
            model.tab = .voice
            model.voice.voices = voices
            model.voice.echo = echo
            host(SetupRoot(model: model), size: SetupRoot.size, name: "settings-voice\(name)", to: dir)
            let whole = VoicePage(model: model, scrolls: false).frame(width: SetupRoot.size.width, height: 1100, alignment: .top)
            host(whole, size: CGSize(width: SetupRoot.size.width, height: 1100), name: "settings-voice\(name)-whole", to: dir)
        }
        model.tab = .model
        host(SetupRoot(model: model), size: SetupRoot.size, name: "settings-model", to: dir)
        model.mode = .onboarding; model.page = .vault
        model.select(.own)
        host(SetupRoot(model: model), size: SetupRoot.size, name: "onboarding-own-server", to: dir)
    }

    private static func host<Page: View>(_ page: Page, size: CGSize, name: String, to dir: URL) {
        for (scheme, palette) in [("light", SetupTheme.light), ("dark", SetupTheme.dark)] {
            let view = NSHostingView(rootView: page.environment(\.palette, palette).background(palette.ground))
            view.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
            view.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = view.appearance
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name)-\(scheme).png"))
            window.close()
        }
    }
}
