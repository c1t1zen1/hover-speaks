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

/// `edit_text` and "undo that" through the agent and the executor. No field is read: a self-test has none of its own.
@MainActor func textEditAgentChecks() async {
    let screen = Frame(jpeg: Data(), pixelSize: CGSize(width: 1000, height: 1000), bounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), displayID: 0)
    func offline() -> Agent {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.withoutPointer = { _ in nil }
        agent.settings.hybridControls = false; agent.settings.judgeRisky = false; agent.settings.clickGuard = false
        agent.settings.voiceReplies = false; agent.settings.taskEvidence = false
        agent.windowInFront = { "Notes" }
        return agent
    }
    func edit(_ arguments: String, editing: Bool, focus: ActionGate.Focus, yes: Bool? = nil) async -> (sent: [String], asked: Int) {
        let agent = offline()
        var sent: [String] = [], asked = 0
        agent.caretAim = { _, whole in editing ? CaretAim(wholeField: whole) : nil }
        agent.guardrail.focus = { _ in focus }
        if let yes {
            agent.asks.standIn = { _ in
                asked += 1; return yes
            }
        }
        agent.executor.standIn = { sent.append($0) }
        _ = await agent.attempt(.init(id: "1", name: "edit_text", arguments: arguments), request: "Change Tuesday to Friday", frame: screen)
        return (sent, asked)
    }
    let note = ActionGate.Focus(kind: .text, label: "Note"), chat = ActionGate.Focus(kind: .chat, label: "Message Camille", oneLine: true)
    let there = #"{"find": "Tuesday", "text": "Friday", "element": "Note", "x": 300, "y": 400}"#, line = #"edittext {"find":"Tuesday","text":"Friday"}"#
    let inside = await edit(there, editing: true, focus: note), outside = await edit(there, editing: false, focus: note)
    check(inside.sent == [line], "a text that has the cursor is not clicked: \(inside.sent)")
    check(outside.sent == ["click 300,400", line], "another one is: \(outside.sent)")
    // Typed as a last resort, a line break is return: asked about like the same text in a write.
    let breaks = #"{"find": "Tuesday", "text": "one\ntwo"}"#
    for yes in [nil, false, true] as [Bool?] {
        let (sent, asked) = await edit(breaks, editing: true, focus: chat, yes: yes)
        check(sent.isEmpty == (yes != true) && asked == (yes == nil ? 0 : 1), "a line break where return sends, answer \(String(describing: yes)): \(sent)")
    }
    // Hover adds this line break itself.
    let under = await edit(#"{"part": "last_line", "insert": "after", "text": "Bye"}"#, editing: true, focus: chat, yes: false)
    check(under.sent.isEmpty && under.asked == 1, "a line of its own where return sends is asked about too: \(under.sent)")
    let plain = await edit(#"{"find": "Tuesday", "text": "Friday"}"#, editing: true, focus: chat, yes: false)
    check(plain.sent == [line] && plain.asked == 0, "changing a word of a draft sends nothing, and does not ask")
    check(
        Agent.typesBlind("edit_text", lines: [line]) && !Agent.typesBlind("edit_text", lines: ["click 1,1", line]), "not in a window that is hidden from Holo")
    check(!BackgroundRequest.permits("edit_text", browser: false), "not in the background")
    check(
        ActionGate.Focus.isTerminal("com.apple.Terminal") && !ActionGate.Focus.isTerminal("com.apple.Notes") && !ActionGate.Focus.isTerminal(nil), "terminals")

    // What "undo that" is about.
    func after(_ steps: (ChangeKeeper) -> Void) -> UndoRule.Change? {
        let keeper = ChangeKeeper()
        steps(keeper)
        return keeper.last?.change
    }
    check(after { _ in } == nil, "nothing yet")
    check(
        after {
            $0.note(.keys); $0.note(.other)
        } == .keys, "a click after the edit is a step of the same request")
    check(
        after {
            $0.note(.keys); $0.newRequest(); $0.note(.other)
        } == .other, "a click for the next request is what was done last")
    check(
        after {
            $0.note(.keys); $0.note(.final(.send))
        } == .final(.send), "a message sent after it is not taken back")
    check(
        after {
            $0.note(.final(.send)); $0.note(.other)
        } == .final(.send), "nor by what followed")
    check(
        after {
            $0.note(.final(.send)); $0.note(.keys)
        } == .keys, "an edit after that is")
    check(
        after {
            $0.note(.keys); $0.forget()
        } == nil, "undone once")
    check(
        after {
            $0.note(.keys); $0.tookBack()
        } == .other, "Hover pressed ⌘Z itself in the same request: the next one would take back the user's work")
    let agent = offline()
    agent.executor.undo.note(.final(.send))
    let reached = InputDriver.reached
    InputDriver.reached = nil
    // Sent: no key is pressed, so none reaches the Mac.
    let sent = await agent.executor.run(["undo", "undo fr"], on: screen, step: 0)
    let typed = await agent.workLoop("undo that", gen: 0, start: 0, gate: nil)
    InputDriver.reached = reached
    if case .answered(let told) = typed {
        check(told == UndoRule.told(.final(.send), app: agent.executor.undo.last?.app, french: false), "a typed one too: \(told)")
    } else {
        check(false, "a typed one is answered: \(typed)")
    }
    check(agent.replyPolicy.showsReply, "and the answer is shown, not “Done”")
    check(sent.finished == UndoRule.told(.final(.send), app: agent.executor.undo.last?.app, french: false) && !sent.failed, "the user is told: \(sent.report)")
}

/// What may have an effect keeps the plain names it had.
func riskyNameChecks() {
    func named(_ said: String, _ name: String) -> Bool { AXTarget.named(said, name, there: false) || AXTarget.named(said, name, there: true) }
    for name in ["Send", "Delete", "Pay", "Place order", "Publish", "Envoyer", "Supprimer", "Löschen", "OK", "Subscribe", "Install", "送信"] {
        check(!named("the blue \(name) button at the top right", name) && !named("the \(name) button", name), "“\(name)” is known by its plain name alone")
        check(AXTarget.named("\(name) button", name, there: false) == AXTarget.exactLabel("\(name) button", name), "and by that as before")
    }
    check(!named("the Archive tab beside Delete", "Tab"), "nor beside one of them")
    check(named("the blue New note button at the top right", "New note") && named("New note button", "New note"), "a plain one is known by more words")
}
