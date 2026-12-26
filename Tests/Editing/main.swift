import AppKit
import ApplicationServices
@testable import DiveKit

// See run.sh. Each edit is checked in the app itself. Where macOS or the app decides ("note"), the answer is printed and does not fail.

let out = URL(fileURLWithPath: CommandLine.arguments[1])
setvbuf(stdout, nil, _IONBF, 0)
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "✓ \(name)" : "✗ \(name)")
    if !ok { failures += 1 }
}
func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
@MainActor func until(_ seconds: Double, _ done: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if done() { return true }
        await pause(0.1)
    }
    return done()
}
@discardableResult func sh(_ command: String) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-c", command]
    p.standardOutput = pipe
    p.standardError = pipe
    try? p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

let display = CGMainDisplayID()
let frame = Frame(jpeg: Data(), pixelSize: CGDisplayBounds(display).size, bounds: CGDisplayBounds(display), displayID: display)
let executor = Executor()
@MainActor func run(_ lines: [String]) async -> BatchResult {
    let batch = await executor.run(lines, on: frame, step: 0)
    for result in batch.results { print("   ", String(result.description.prefix(400))) }
    return batch
}
@MainActor func shown() -> String? { FieldText.focusedField().flatMap { AXRead.attr($0, kAXValueAttribute) as? String } }
@MainActor func app() -> NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

/// Opens a file in an app and waits until its text has the cursor.
@MainActor func open(_ name: String, _ text: String, in id: String = "com.apple.TextEdit") async -> Bool {
    let file = out.appendingPathComponent(name)
    try? Data(text.utf8).write(to: file)
    sh("open -b \(id) '\(file.path)'")
    let front = await until(20) { app()?.bundleIdentifier == id && shown() != nil }
    if !front { print("  in front: \(app()?.bundleIdentifier ?? "nothing"), focus: \(FieldText.focusedRole() ?? "none")") }
    return front
}
/// Where a letter is on the screen.
@MainActor func place(_ index: Int) -> CGPoint? {
    guard let field = FieldText.focusedField() else { return nil }
    var range = CFRange(location: index, length: 1), answer: CFTypeRef?, rect = CGRect.zero
    guard let asked = AXValueCreate(.cfRange, &range),
        AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute as CFString, asked, &answer) == .success, let answer,
        AXValueGetValue(answer as! AXValue, .cgRect, &rect)
    else { return nil }
    return CGPoint(x: rect.minX + 1, y: rect.midY)
}

sh("defaults write com.apple.TextEdit NSQuitAlwaysKeepsWindows -bool false; defaults write com.apple.TextEdit ApplePersistenceIgnoreState -bool true")
check(AXIsProcessTrusted(), "this Mac lets the test use Accessibility")

// MARK: a plain text

let milk = "🎧 Milk on Tuesday\nBread\nEggs. Call Ana. Then rest."
if await open("plain.txt", milk) {
    var batch = await run([TextEdit(find: "tuesday", text: "friday").line])
    check(
        !batch.failed && batch.fieldStatus == .matched && shown() == "🎧 Milk on Friday\nBread\nEggs. Call Ana. Then rest.",
        "a word is changed: \(shown() ?? "")")

    batch = await run(["undo"])
    check(shown() == milk && batch.finished == "I put back “Tuesday” in place of “Friday” in TextEdit.", "undo that: \(batch.finished ?? "") \(shown() ?? "")")
    batch = await run(["undo"])
    check(shown() == milk && batch.finished == UndoRule.told(.nothing, app: nil, french: false), "once: \(batch.finished ?? "")")

    batch = await run([TextEdit(part: .lastSentence, text: "").line])
    check(shown() == "🎧 Milk on Tuesday\nBread\nEggs. Call Ana.", "the last sentence is deleted: \(shown() ?? "")")
    batch = await run([TextEdit(find: "Bread", insert: .after, text: ", butter\nHam").line])
    check(shown() == "🎧 Milk on Tuesday\nBread, butter\nHam\nEggs. Call Ana.", "words and a line are added: \(shown() ?? "")")
    let before = shown()
    batch = await run([TextEdit(find: "a", text: "x").line])
    check(batch.failed && shown() == before, "several places change nothing")
    // The app's own undo knows the edits made through Accessibility.
    try? await executor.input.press(["cmd", "z"])
    await pause(0.4)
    print("note: after ⌘Z the text is “\(shown() ?? "")”")

    // MARK: the cursor goes where Holo points

    _ = await run(["press cmd+a", "type One two\\nThree four\\nFive six", "press cmd+down"])
    check(shown() == "One two\nThree four\nFive six", "a new text: \(shown() ?? "")")
    if let four = place(18), let point = frame.grid(four), let field = FieldText.focusedField() {
        let target = frame.point(Double(point.x), Double(point.y))
        var aim = FieldText.aim(at: target, wholeField: false)
        print(
            "note: length \(aim?.length ?? -1), cursor \(aim?.selection.map { "\($0)" } ?? "unknown") at \(aim?.bounds.map { "\($0)" } ?? "unknown"), aim \(target)"
        )
        aim?.trace = executor.caret
        check(aim?.verdict(at: target) == .click, "another place of the text needs the click: \(aim?.verdict(at: target).rawValue ?? "no field")")
        let old = aim?.selection
        let intent = FieldText.Intent(pid: app()?.processIdentifier, description: "Note", point: target, witness: nil, submit: false, caret: old)
        batch = await executor.run(["click \(point.x),\(point.y)", "type  and a half"], on: frame, step: 0, witness: nil, edit: intent)
        print("   ", batch.report)
        check(shown() == "One two\nThree four and a half\nFive six", "the words land there: \(shown() ?? "")")
        check(batch.fieldStatus == .matched, "and the check follows the cursor: \(batch.fieldStatus?.rawValue ?? "none")")
        batch = await run(["undo"])
        check(shown() == "One two\nThree four\nFive six", "undone: \(batch.finished ?? "") \(shown() ?? "")")

        // Double-click a word, then write: it is replaced.
        if let two = place(5).flatMap(frame.grid) {
            _ = await run(["doubleclick \(two.x),\(two.y)"])
            await pause(0.2)
            var on = FieldText.aim(at: frame.point(Double(two.x), Double(two.y)), wholeField: false)
            on?.trace = executor.caret
            check(
                on?.verdict(at: frame.point(Double(two.x), Double(two.y))) == .selection, "a selected word needs no click: \(on.map { "\($0)" } ?? "no field")")
        } else {
            check(false, "the place of a word")
        }

        // MARK: without orders from Accessibility

        let text = shown() ?? "", words = (text as NSString).range(of: "Five")
        let part = FieldText.PartEdit(
            TextEdit.Change(before: text, range: words, text: "Nine"), in: field, pid: app()?.processIdentifier ?? 0, app: "com.apple.TextEdit",
            selection: FieldText.selection(in: field))
        let selected = try? await part.select(with: executor.input, checking: {})
        check(selected == true, "the arrow keys select the words: \(FieldText.selection(in: field).map { "\($0)" } ?? "unknown")")
        if selected == true {
            try? await executor.input.type("Nine", lineBreak: .full)
            check(await until(1) { shown() == "One two\nThree four\nNine six" }, "and typing replaces them: \(shown() ?? "")")
        }

        // MARK: an app that does not answer

        let owner = app()?.processIdentifier ?? 0
        if let witness = ClickWitness.capture(target) {
            let quick = await witness.sight(at: target)
            check(quick.sight == .same, "the text is there: \(quick)")
            kill(owner, SIGSTOP)
            let start = Date()
            let sight = await witness.sight(at: target), waited = Date().timeIntervalSince(start)
            var slow: String?
            do { try await witness.validate(at: target) } catch { slow = "\(error)" }
            var plain = witness
            plain.strict = false
            var went = true
            do { try await plain.validate(at: target, looksSame: { true }) } catch { went = false }
            kill(owner, SIGCONT)
            check(sight.sight == .slow, "a frozen app is slow, not gone: \(sight), after \(waited) s")
            check(waited < 1.5, "and is not waited for long")
            check(slow == ControlSight.unchecked, "a click that needs its control is held: \(slow ?? "it went")")
            check(went, "another one goes by its picture")
            let after = await until(5) { shown() != nil }
            check(after, "the app goes on")
        } else {
            check(false, "the text under the pointer: \(ClickWitness.look(target))")
        }
    } else {
        check(false, "the place of a letter")
    }
} else {
    check(false, "TextEdit opens a plain text")
}

// MARK: a text with looks

sh("osascript -e 'tell application \"TextEdit\" to close every document saving no'")
let rich = #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}\f0\fs28 Meet on {\b Tuesday} at {\i noon} with Ana.}"#
if await open("rich.rtf", rich), await until(5, { shown()?.contains("Tuesday") == true }) {
    _ = await run([TextEdit(find: "on Tuesday at", text: "on Friday at").line])
    check(shown()?.hasPrefix("Meet on Friday at noon with Ana.") == true, "a word of a text with looks: \(shown() ?? "")")
    _ = await run(["press cmd+s"])
    await pause(1)
    let html = sh("textutil -convert html -stdout '\(out.appendingPathComponent("rich.rtf").path)'")
    check(html.contains("<b>Friday</b>") && html.contains("<i>noon</i>"), "the looks stay: \(html.components(separatedBy: "<body>").last ?? html)")
} else {
    check(false, "TextEdit opens a text with looks: \(shown() ?? "")")
}
sh("osascript -e 'tell application \"TextEdit\" to close every document saving no'")

// MARK: a page

// A page may hide its text or ignore the order: then nothing may change, and Holo is told.
let page = "<title>Editing</title><textarea id=t autofocus rows=6 cols=60 style='font-size:20px'>Meet on Tuesday at noon.\nBring water.</textarea>"
if await open("page.html", page, in: "com.apple.Safari") {
    await pause(1)
    let before = shown()
    let batch = await run([TextEdit(find: "Tuesday", text: "Friday").line])
    let done = !batch.failed && shown() == "Meet on Friday at noon.\nBring water."
    check(done || batch.failed && shown() == before, "Safari: changed, or left alone and said so: \(shown() ?? "")")
    print("note: Safari \(done ? "took the edit" : "did not take the edit")")
    if done {
        let back = await run(["undo"])
        check(shown() == before, "Safari: undone: \(back.finished ?? "") \(shown() ?? "")")
    }
} else {
    print("note: Safari's text did not get the cursor")
}
sh("screencapture -x '\(out.path)/end.png'")

print(failures == 0 ? "✓ all passed" : "✗ \(failures) failed")
for id in ["com.apple.TextEdit", "com.apple.Safari"] { NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.forceTerminate() } }
exit(failures == 0 ? 0 : 1)
