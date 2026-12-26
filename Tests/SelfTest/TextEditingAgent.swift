import ApplicationServices
import Foundation
@testable import DiveKit

// Clicks and text edits as the agent runs them. Nothing reaches the Mac: the lines go to a stand-in.

/// The same through the agent: what reaches the app for one `write`.
@MainActor func caretAgentChecks() async {
    let screen = Frame(jpeg: Data(), pixelSize: CGSize(width: 1000, height: 1000), bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    func sent(_ arguments: String, _ caret: CaretAim?) async -> [String] {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false  // it reads the real screen under the point
        agent.settings.judgeRisky = false; agent.settings.clickGuard = false; agent.settings.voiceReplies = false
        agent.settings.taskEvidence = false  // it asks which app is in front
        agent.windowInFront = { "Notes" }
        agent.guardrail.focus = { _ in ActionGate.Focus(kind: .text, label: "Note") }
        agent.caretAim = { _, whole in caret.map { whole ? CaretAim(wholeField: true) : $0 } }
        var lines: [String] = []
        agent.executor.standIn = { lines.append($0) }
        _ = await agent.attempt(.init(id: "1", name: "write", arguments: arguments), request: "Add butter after bread", frame: screen)
        return lines
    }
    let caret = CaretAim(length: 15, selection: NSRange(location: 15, length: 0), bounds: CGRect(x: 140, y: 700, width: 1, height: 18))
    let there = #"{"element": "Note", "x": 180, "y": 300, "text": "butter"}"#
    let moved = await sent(there, caret)
    check(moved == ["click 180,300", "type butter"], "the click of a write elsewhere in the text is kept: \(moved)")
    let same = await sent(#"{"element": "Note", "x": 141, "y": 709, "text": "butter"}"#, caret)
    check(same == ["type butter"], "at the cursor it is not needed: \(same)")
    let whole = await sent(#"{"element": "Note", "x": 180, "y": 300, "text": "butter", "mode": "append"}"#, caret)
    check(whole == ["appendtext butter"], "nor for the end of the text: \(whole)")
    let elsewhere = await sent(there, nil)
    check(elsewhere == ["click 180,300", "type butter"], "another field gets its click: \(elsewhere)")
}

/// What Accessibility answers, as the click reads it.
func controlAnswerChecks() {
    check(AXRead.Miss(.cannotComplete) == .slow, "no answer in time is not an empty place")
    for error in [AXError.invalidUIElement, .noValue, .attributeUnsupported, .notImplemented, .apiDisabled, .failure] {
        check(AXRead.Miss(error) == .nothing, "\(error.rawValue) is an answer")
    }
}
