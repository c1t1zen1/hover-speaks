import AppKit
import DiveKit
import SwiftUI

/// The choices about Hover's speech. The Voice page and the menus both read and change them here, so they always agree.
@MainActor final class VoiceSettings: ObservableObject {
    enum Echo: Equatable { case untested, running, passed, heardItself, failed(String), refused(String) }

    @Published private(set) var replies = Preferences.voiceReplies
    @Published private(set) var talk = Preferences.talk
    @Published private(set) var speed = Preferences.speechSpeed
    @Published private(set) var bargeIn = Preferences.bargeIn
    /// The echo test of this launch.
    @Published var echo: Echo = .untested
    @Published var voices: [SpeechVoice] = []
    /// The voices were asked for at least once.
    @Published var loaded = false
    /// The voice whose sample plays.
    @Published private(set) var playing: SpeechVoice?
    @Published private(set) var problem: String?
    private var sample = 0

    /// Speech went on or off: the running agent and the menus follow.
    var onReplies: ((Bool) -> Void)?
    /// Something the menus show changed.
    var onChange: (() -> Void)?
    /// The microphone is listening: what Hover plays now, it would hear as a request.
    var microphoneOpen: () -> Bool = { false }
    var taskRunning: () -> Bool = { false }
    /// Snapshots show made-up voices.
    var frozen = false

    var language: String { VoiceList.language(spoken: SpokenLanguage.chosen, preferred: Locale.preferredLanguages) }

    var languageName: String {
        SpokenLanguage.all.first { $0.code == language }?.name ?? Locale(identifier: "en").localizedString(forLanguageCode: language) ?? language
    }

    var groups: [VoiceList.Group] {
        let region = language == "en" ? Preferences.speechLocale : Locale.preferredLanguages.first { $0.hasPrefix(language) } ?? language
        return VoiceList.groups(voices, language: language, region: region)
    }

    /// Nil: the best voice installed.
    var chosen: SpeechVoice? {
        let engine = Preferences.voiceEngine
        return VoiceList.chosen(groups, engine: engine, id: Preferences.voice(engine, language: language))
    }

    func refresh() {
        guard !frozen else { return }
        Task {
            let found = await AppleVoices.shared.voices() + LocalVoices.shared.voices()
            let changed = found != voices
            voices = found
            loaded = true
            if changed { onChange?() }
        }
    }

    func setReplies(_ on: Bool) {
        Preferences.voiceReplies = on
        replies = on
        if !on { stopSample() }
        onReplies?(on)
    }

    func setTalk(_ value: Talk) {
        Preferences.talk = value
        talk = value
        onChange?()
    }

    func setSpeed(_ value: Double) {
        Preferences.speechSpeed = (value * 10).rounded() / 10
        speed = Preferences.speechSpeed
    }

    /// Nil: back to the best voice, Apple's first.
    func choose(_ voice: SpeechVoice?) {
        if let voice {
            Preferences.voiceEngine = voice.engine
            Preferences.setVoice(voice, engine: voice.engine, language: language)
        } else {
            Preferences.voiceEngine = .apple
            for engine in SpeechVoice.Engine.allCases { Preferences.setVoice(nil, engine: engine, language: language) }
        }
        objectWillChange.send()
        onChange?()
    }

    /// Plays a sample of a voice, or stops it when it is the one playing.
    func play(_ voice: SpeechVoice) {
        let same = playing == voice
        stopSample()
        problem = nil
        guard !same else { return }
        guard echo != .running else { return }
        guard !microphoneOpen() else {
            problem = "Stop listening (⌃H) to hear a sample."
            return
        }
        let this = sample
        playing = voice
        Task {
            do {
                try await SpeechPreview.play(voice, speed: speed)
            } catch {
                if this == sample, !(error is CancellationError) { problem = "\(voice.name) made no sound." }
            }
            if this == sample { playing = nil }
        }
    }

    func stopSample() {
        sample += 1
        playing = nil
        SpeechPreview.stop()
    }

    /// Talking over Hover can be switched on only after the echo test passed.
    var canTalkOver: Bool { bargeIn || echo == .passed }

    func setBargeIn(_ on: Bool) {
        guard !on || echo == .passed else { return }
        Preferences.bargeIn = on
        bargeIn = on
    }

    func runEchoTest() {
        guard echo != .running else { return }
        guard Terms.accepted else { return SetupWindowController.shared.showOnboarding(page: .terms) }
        guard PermissionKind.microphone.state == .granted else {
            echo = .refused("Allow the microphone first, in Permissions.")
            return
        }
        guard !microphoneOpen(), !taskRunning() else {
            echo = .refused("Stop listening and any task first, then run the test.")
            return
        }
        stopSample()
        echo = .running
        Task { finishEchoTest(await EchoTest.run()) }
    }

    /// A test that did not pass switches talking over Hover off.
    private func finishEchoTest(_ result: EchoTest.Result) {
        switch result {
        case .passed: echo = .passed
        case .heardItself: echo = .heardItself
        case .failed(let why): echo = .failed(why)
        }
        if result != .passed { setBargeIn(false) }
    }
}

/// Settings, Voice: which voice speaks, how fast and how much.
struct VoicePage: View {
    @ObservedObject var model: SetupModel
    /// Off for a snapshot of the whole page, taller than the window.
    var scrolls = true

    var body: some View {
        if scrolls {
            ScrollView { VoiceForm(voice: model.voice) }
        } else {
            VoiceForm(voice: model.voice)
        }
    }
}

private struct VoiceForm: View {
    @ObservedObject var voice: VoiceSettings
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageTitle(title: nil, lead: "What Hover says aloud. The full text is always on screen.")
            HStack {
                Text("Speak replies").font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink)
                Spacer()
                Toggle("Speak replies", isOn: Binding(get: { voice.replies }, set: { voice.setReplies($0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(p.accent)
            }
            .padding(.horizontal, 16).frame(height: 48).panel()
            section("How much Hover says") {
                ForEach(Array(Talk.allCases.enumerated()), id: \.element) { i, talk in
                    if i > 0 { rule }
                    ChoiceRow(title: VoiceList.title(talk), detail: VoiceList.line(talk), chosen: voice.talk == talk) { voice.setTalk(talk) }
                }
            }
            voices
            section("Speed") {
                HStack(spacing: 14) {
                    Slider(value: Binding(get: { voice.speed }, set: { voice.setSpeed($0) }), in: 0.5...2, step: 0.1) { Text("Speed") }
                        .labelsHidden().tint(p.accent)
                        .accessibilityLabel("Speaking speed").accessibilityValue(VoiceList.speed(voice.speed))
                    Text(VoiceList.speed(voice.speed)).font(SetupTheme.mono(13)).foregroundStyle(p.ink).frame(width: 40, alignment: .trailing)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16).frame(height: 48)
            }
            talkOver
        }
        .padding(.horizontal, 48).padding(.top, 8).padding(.bottom, 32)
        .onAppear { voice.refresh() }
        .onDisappear { voice.stopSample() }
    }

    private var voices: some View {
        let groups = voice.groups
        let chosen = voice.chosen
        let apple = groups.first { $0.engine == .apple }?.voices ?? []
        let local = groups.first { $0.engine == .local }?.voices ?? []
        return section("Voice · \(voice.languageName)") {
            if !voice.loaded {
                note("Looking for voices…")
            } else {
                ChoiceRow(title: "Automatic", detail: "The best voice installed", chosen: chosen == nil) { voice.choose(nil) }
                heading(VoiceList.title(.apple))
                if apple.isEmpty { note("No Apple voice for this language is installed.") }
                rows(apple, chosen: chosen)
                if VoiceList.onlyBasicApple(groups) { betterVoices }
                heading(VoiceList.title(.local))
                if local.isEmpty { note("No MashMouth voice is ready for this language.") }
                rows(local, chosen: chosen)
            }
            if let problem = voice.problem {
                rule
                note(problem, color: p.bad)
            }
        }
    }

    private func rows(_ voices: [SpeechVoice], chosen: SpeechVoice?) -> some View {
        ForEach(voices, id: \.self) { item in
            rule
            HStack(spacing: 0) {
                ChoiceRow(title: item.name, detail: item.detail, chosen: chosen == item) { voice.choose(item) }
                let playing = voice.playing == item
                Button {
                    voice.play(item)
                } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 11)).frame(width: 12)
                }
                .buttonStyle(QuietButton())
                .padding(.trailing, 12)
                .accessibilityLabel(playing ? "Stop the sample of \(item.name)" : "Play a sample of \(item.name)")
                .help(playing ? "Stop" : "Play a sample")
            }
        }
    }

    private var betterVoices: some View {
        VStack(alignment: .leading, spacing: 8) {
            rule
            VStack(alignment: .leading, spacing: 8) {
                Text(VoiceList.downloadHint(macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion))
                    .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                Button("Open Accessibility Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent")!)
                }
                .buttonStyle(QuietButton())
            }
            .padding(.horizontal, 16).padding(.bottom, 4)
        }
        .padding(.bottom, 8)
    }

    private var talkOver: some View {
        section("Interrupting") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Talk over Hover to stop it").font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink)
                    Spacer()
                    Toggle("Talk over Hover to stop it", isOn: Binding(get: { voice.bargeIn }, set: { voice.setBargeIn($0) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(p.accent).disabled(!voice.canTalkOver)
                }
                Text("First a test: Hover speaks for a few seconds with the microphone on, to check it does not hear itself. Stay quiet.")
                    .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(voice.echo == .untested ? "Run echo test" : "Run again") { voice.runEchoTest() }
                        .buttonStyle(QuietButton()).disabled(voice.echo == .running).fixedSize()
                    echoResult
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder private var echoResult: some View {
        switch voice.echo {
        case .untested: EmptyView()
        case .running: outcome(.waiting, "Testing. Please stay quiet.")
        case .passed: outcome(.granted, "Passed: Hover did not hear itself.")
        case .heardItself: outcome(.denied, "Hover heard its own voice, so this stays off. Headphones may help.")
        case .failed(let why): outcome(.denied, "The test did not run, so this stays off. \(why)")
        case .refused(let why): outcome(.idle, why)
        }
    }

    private func outcome(_ kind: StatusMark.Kind, _ text: String) -> some View {
        HStack(spacing: 8) {
            if kind != .idle { StatusMark(kind: kind, size: 16).accessibilityHidden(true) }
            Text(text).font(SetupTheme.sans(12.5)).foregroundStyle(p.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(SetupTheme.sans(13, .semibold)).foregroundStyle(p.soft).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel()
        }
    }

    private var rule: some View { Rectangle().fill(p.hairline).frame(height: 1) }

    private func heading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rule
            Text(title).font(SetupTheme.sans(12, .semibold)).foregroundStyle(p.faint)
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func note(_ text: String, color: Color? = nil) -> some View {
        Text(text).font(SetupTheme.sans(12.5)).foregroundStyle(color ?? p.soft).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// One of several: a ring, filled when chosen, the name and a small detail.
private struct ChoiceRow: View {
    let title: String
    let detail: String
    let chosen: Bool
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle().strokeBorder(chosen ? p.accent : p.faint, lineWidth: chosen ? 5 : 1).frame(width: 16, height: 16)
                Text(title).font(SetupTheme.sans(13.5, chosen ? .semibold : .regular)).foregroundStyle(p.ink)
                Text(detail).font(SetupTheme.sans(12)).foregroundStyle(p.soft).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickCursor()
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
