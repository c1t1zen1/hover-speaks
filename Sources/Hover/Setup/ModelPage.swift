import DiveKit
import SwiftUI

/// Settings, Model: who runs the model that looks at the screen. A server of the user's own is tested before it can be used.
struct ModelPage: View {
    enum Source: String, CaseIterable {
        case h, local, provider
        var title: String {
            switch self {
            case .h: "H Models"
            case .local: "On this Mac or your network"
            case .provider: "Another provider"
            }
        }
    }

    /// What a test was run on: "Use" is offered only while the fields still hold it.
    private struct Tried: Equatable { let address, model, key: String }

    @ObservedObject var model: SetupModel
    /// In the setup, under the choice between H and a server of the user's own: the form of that server alone.
    let embedded: Bool
    @Environment(\.palette) private var p

    @State private var source = Source.h
    @State private var address = ""
    @State private var name = ""
    @State private var key = ""
    @State private var models: [String] = []
    @State private var working = false
    @State private var message: String?
    @State private var good = false
    @State private var passed: (Tried, ServerFacts)?
    @State private var inUse = Source.h
    @State private var fallback = Preferences.fallbackToH

    /// Written out: the private state would make the generated one private.
    init(model: SetupModel, embedded: Bool = false) {
        self.model = model
        self.embedded = embedded
    }

    private var tried: Tried { Tried(address: address, model: name, key: key) }
    private var url: URL? { ServerAddress.parse(address) }

    var body: some View {
        Group {
            if embedded { form } else { ScrollView { form.padding(.horizontal, 48).padding(.vertical, 12) }.background(p.ground) }
        }
        .onAppear(perform: load)
        .onChange(of: source) { _, _ in
            message = nil; passed = nil; models = []
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Model server", selection: $source) {
                ForEach(Source.allCases.filter { $0 != .h || !embedded }, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if source == .h {
                hCard
            } else {
                serverCard
                fallbackCard
                if let url { WhereDataGoes(place: OwnServer.place(url), mayUseH: fallback) }
            }
        }
    }

    private var hCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Holo runs on H’s servers. Your requests and screenshots are sent to H.")
                .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                StatusMark(kind: model.hasHoloKey ? .granted : .idle, size: 15)
                Text(model.hasHoloKey ? "Signed in" : "Not signed in").font(SetupTheme.sans(13, .medium)).foregroundStyle(p.ink)
                Spacer()
                Button("Open the Vault") { model.tab = .vault }.buttonStyle(LinkButton())
                if inUse == .h {
                    Text("In use").font(SetupTheme.sans(12.5)).foregroundStyle(p.faint)
                } else {
                    // While nothing leaves this Mac, signing in is off too: H is chosen first.
                    Button("Use H Models", action: useH).buttonStyle(PrimaryButton()).disabled(!model.hasHoloKey && !model.localOnly)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                source == .local
                    ? "An OpenAI-compatible server you run, with a model that reads pictures and calls tools."
                    : "An OpenAI-style address and key. Your requests and screenshots are sent to that provider."
            )
            .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            field("Address", TextField(source == .local ? "http://127.0.0.1:8080/v1" : "https://api.example.com/v1", text: $address))
            HStack(spacing: 8) {
                field("Model", TextField("Its name, or pick one", text: $name))
                if !models.isEmpty {
                    Menu("Pick") { ForEach(models, id: \.self) { id in Button(id) { name = id } } }.fixedSize()
                }
                Button("Find models") { test(listOnly: true) }.buttonStyle(QuietButton()).disabled(url == nil || working)
            }
            field(source == .local ? "Key (if it asks)" : "Key", SecureField("Leave empty to keep the saved one", text: $key))
            HStack(spacing: 10) {
                if working {
                    StatusMark(kind: .waiting, size: 15)
                    Text("Asking the server…").font(SetupTheme.sans(12.5)).foregroundStyle(p.soft)
                } else if let message {
                    Text(message).font(SetupTheme.sans(12.5)).foregroundStyle(good ? p.good : p.bad).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Test") { test(listOnly: false) }.buttonStyle(QuietButton()).disabled(url == nil || name.isEmpty || working)
                Button("Use", action: use).buttonStyle(PrimaryButton()).disabled(passed?.0 != tried || working)
            }
        }
        .padding(16).panel()
    }

    private var fallbackCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { fallback }, set: setFallback)) {
                Text("Use H when my server does not answer (sends your screen to H)")
            }
            .toggleStyle(CheckBox())
            if fallback && !model.hasHoloKey {
                Text("This needs your H account: sign in from the Vault.").font(SetupTheme.sans(12)).foregroundStyle(p.faint)
            }
        }
        .padding(.horizontal, 4)
    }

    private func field(_ title: String, _ content: some View) -> some View {
        HStack(spacing: 10) {
            Text(title).font(SetupTheme.sans(12.5, .medium)).foregroundStyle(p.ink).frame(width: 96, alignment: .leading)
            content
                .textFieldStyle(.plain).font(SetupTheme.mono(12.5)).foregroundStyle(p.ink)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.raised))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.hairline, lineWidth: 1))
        }
    }

    private func load() {
        let server = ModelServer.current
        if let base = server.base {
            inUse = Preferences.modelSource.flatMap(Source.init(rawValue:)) ?? (ServerAddress.isNear(base) ? .local : .provider)
            if inUse == .h { inUse = ServerAddress.isNear(base) ? .local : .provider }
            address = base.absoluteString
            name = server.model ?? ""
        } else {
            inUse = .h
        }
        source = embedded && inUse == .h ? .local : inUse
    }

    /// An empty key field means the key saved for this address.
    private func test(listOnly: Bool) {
        guard let url else { return }
        let run = tried
        let token = key.isEmpty ? Credentials.ownKey(for: url) : key
        working = true
        message = nil
        passed = nil
        Task {
            let report = await ServerCheck.report(
                base: url, key: token, model: listOnly ? nil : run.model, toolChoice: Preferences.toolChoice,
                timeout: Preferences.ownServerTimeout)
            working = false
            guard run == tried else { return }  // edited meanwhile
            good = report.result.passed
            message = report.result.sentence(url)
            switch report.result {
            case .ready(let found), .noModel(let found): models = found
            default: break
            }
            if listOnly {
                if name.isEmpty, models.count == 1 { name = models[0] }
            } else if good {
                passed = (run, report.facts)
                message = "It works: the model reads pictures, calls tools and clicks in the right place."
            }
        }
    }

    private func use() {
        guard let url, let (run, facts) = passed, run == tried else { return }
        if !key.isEmpty, !Credentials.setOwnKey(key, for: url) {
            (good, message) = (false, "The key could not be saved in the Vault, so nothing was changed.")
            return
        }
        Preferences.setFacts(facts, url, model: name)  // and forgets what was learned before: the server may have changed
        Preferences.baseURL = url.absoluteString
        Preferences.model = name
        Preferences.modelSource = source.rawValue
        inUse = source
        key = ""
        passed = nil
        (good, message) = (true, "In use from your next request.")
        model.serverChanged()
    }

    private func useH() {
        OwnServer.leave()
        inUse = .h
        model.serverChanged()
    }

    private func setFallback(_ on: Bool) {
        fallback = on
        Preferences.fallbackToH = on
        model.serverChanged()
    }
}
