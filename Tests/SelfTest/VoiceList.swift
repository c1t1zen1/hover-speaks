import Foundation
@testable import DiveKit

// Which voices the Voice page and the menus show.
func voiceListChecks() {
    func apple(_ name: String, _ language: String = "en-US", _ detail: String = "", id: String? = nil) -> SpeechVoice {
        SpeechVoice(engine: .apple, id: id ?? "com.apple.voice.\(name).\(language)", name: name, language: language, detail: detail)
    }
    func local(_ name: String, _ model: String, _ language: String = "en") -> SpeechVoice {
        SpeechVoice(engine: .local, id: "\(model)/\(name)", name: name, language: language, detail: model)
    }
    check(VoiceList.language(spoken: "fr", preferred: ["en-US"]) == "fr", "the chosen spoken language comes first")
    check(VoiceList.language(spoken: nil, preferred: ["de-CH", "en"]) == "de", "else the Mac's first language")
    check(VoiceList.language(spoken: nil, preferred: []) == "en", "else English")

    let ava = apple("Ava", "en-US", "Premium")
    let kate = apple("Kate", "en-GB", "Enhanced")
    let sam = apple("Samantha")
    let daniel = apple("Daniel", "en-GB")
    let albert = apple("Albert", id: "com.apple.speech.synthesis.voice.Albert")
    let thomas = apple("Thomas", "fr-FR")
    let anna = local("anna", "phonon-31m")
    let heart = local("heart", "kokoro-82m")
    let heartGB = local("heart", "kokoro-82m", "en-GB")
    let all = [albert, daniel, thomas, anna, sam, kate, heartGB, heart, ava]
    let groups = VoiceList.groups(all, language: "en", region: "en-US")
    check(groups.map(\.engine) == [.apple, .local], "grouped by engine, Apple first")
    check(groups.first?.voices == [ava, kate, sam, daniel, albert], "Premium, Enhanced, the accent, and novelty voices last")
    check(groups.last?.voices == [heart, anna], "local voices by model, one line for a voice with two accents")
    check(VoiceList.groups(all, language: "fr-FR", region: "en-US") == [.init(engine: .apple, voices: [thomas])], "one language only")
    check(VoiceList.groups(all, language: "ja", region: "en-US").isEmpty, "no voice, no group")
    check(VoiceList.groups([], language: "en", region: "en-US").isEmpty, "an empty list")

    check(VoiceList.chosen(groups, engine: .apple, id: kate.id) == kate, "the chosen voice")
    check(VoiceList.chosen(groups, engine: .local, id: kate.id) == nil, "a choice belongs to its engine")
    check(VoiceList.chosen(groups, engine: .apple, id: "gone") == nil && VoiceList.chosen(groups, engine: .apple, id: nil) == nil, "none")

    check(VoiceList.menu(groups, chosen: nil) == [ava, kate, sam, daniel, albert, heart, anna], "all of them when they fit")
    let many = (10..<30).map { apple("v\($0)") }
    let locals = (10..<15).map { local("l\($0)", "kokoro-82m") }
    let big = VoiceList.groups(many + locals, language: "en", region: "en-US")
    let short = VoiceList.menu(big, chosen: nil)
    check(short.count == 8 && short.filter { $0.engine == .local }.count == 3, "at most eight, with room for local ones")
    let last = VoiceList.menu(big, chosen: many[19])
    check(last.count == 8 && last.contains(many[19]), "the chosen Apple voice is always there")
    check(VoiceList.menu(big, chosen: locals[4]).contains(locals[4]), "and the chosen local one")
    let onlyLocal = VoiceList.groups(locals + locals.map { local($0.name + "b", "ming") }, language: "en", region: "en-US")
    check(VoiceList.menu(onlyLocal, chosen: nil).count == 8, "local voices fill the menu when Apple has none")
    check(VoiceList.menu([], chosen: nil).isEmpty, "an empty menu")

    check(!VoiceList.onlyBasicApple(groups), "a Premium voice is installed")
    check(VoiceList.onlyBasicApple(VoiceList.groups([sam, anna], language: "en", region: "en-US")), "only basic Apple voices")
    check(VoiceList.onlyBasicApple([]), "no Apple voice at all")
    check(VoiceList.downloadHint(macOS: 15).contains("Spoken Content"), "the name before macOS 26")
    check(VoiceList.downloadHint(macOS: 26).contains("Read & Speak"), "the name from macOS 26")

    check(VoiceList.menuTitle(ava) == "Ava (Premium)" && VoiceList.menuTitle(sam) == "Samantha", "menu titles")
    check(VoiceList.speed(1) == "1×" && VoiceList.speed(1.1000000000000003) == "1.1×" && VoiceList.speed(0.5) == "0.5×", "speed")
    check(Talk.allCases.map { VoiceList.title($0) } == ["Quiet", "Normal", "Chatty"], "talk titles")
}
