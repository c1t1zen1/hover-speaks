import AppKit
import ApplicationServices
@testable import DiveKit

// See run.sh. What the user sees when Hover works for them: the pointer goes to each control, the click lands, another app comes to the
// front, and the model gets a picture of the whole screen. Each is checked in the Mac itself, not in what Hover says of it.

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
setvbuf(stdout, nil, _IONBF, 0)
setenv("HOVER_LOG_ROOT", out.appendingPathComponent("logs").path, 1)
setenv("HOLO_API_KEY", "none", 1)
var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "✓ \(name)" : "✗ \(name)")
    if !ok { failures += 1 }
}
func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
@MainActor func until(_ seconds: Double, _ done: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if await done() { return true }
        await pause(0.1)
    }
    return false
}
func sh(_ command: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-c", command]
    try? p.run()
    p.waitUntilExit()
}

// MARK: the apps

func windows(_ pid: pid_t) -> [AXUIElement] {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 1)
    return AXRead.attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
}
func elements(_ pid: pid_t) -> [AXUIElement] {
    var found: [AXUIElement] = [], next = windows(pid)
    while !next.isEmpty, found.count < 2000 {
        let e = next.removeFirst()
        found.append(e)
        next += AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    return found
}
func names(_ e: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXIdentifierAttribute].map { AXRead.string(e, $0) }
}
func find(_ pid: pid_t, _ name: String, role: String) -> CGRect? {
    elements(pid).first { AXRead.string($0, kAXRoleAttribute) == role && (name.isEmpty || names($0).contains(name)) }.flatMap(AXRead.rect)
}
func shown(_ pid: pid_t) -> String {
    let all = elements(pid).flatMap(names).filter { !$0.isEmpty }.joined(separator: "\n")
    return String(String.UnicodeScalarView(all.unicodeScalars.filter { $0.properties.generalCategory != .format }))
}
@MainActor func open(_ id: String, _ item: String = "", at place: CGPoint) async -> pid_t {
    for old in NSRunningApplication.runningApplications(withBundleIdentifier: id) { old.forceTerminate() }
    _ = await until(5) { NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    sh("open -b \(id) \(item) --args -ApplePersistenceIgnoreState YES")
    _ = await until(40) { NSRunningApplication.runningApplications(withBundleIdentifier: id).first.map { !windows($0.processIdentifier).isEmpty } ?? false }
    await pause(1.5)
    let pid = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier ?? 0
    var origin = place
    if let window = windows(pid).first, let value = AXValueCreate(.cgPoint, &origin) {
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }
    await pause(0.5)
    return pid
}
var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
@MainActor func front(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

// MARK: a task

let screen = CGDisplayBounds(CGMainDisplayID())
func grid(_ p: CGPoint) -> (Int, Int) {
    (Int(((p.x - screen.minX) / screen.width * 1000).rounded()), Int(((p.y - screen.minY) / screen.height * 1000).rounded()))
}
typealias Step = @MainActor () -> Script.Call
let script = try Script(port: 18244)
/// Where the pointer was sent, and where it was at the next step.
var sent: [(what: String, to: CGPoint, was: CGPoint?)] = []

func click(_ name: String, in pid: pid_t, role: String = "AXButton", tool: String = "click", _ more: [String: Any] = [:]) -> Step {
    {
        guard let r = find(pid, name, role: role) else {
            print("  no “\(name)” to click")
            return ("answer", ["content": "Not found."])
        }
        let middle = CGPoint(x: r.midX, y: r.midY), (x, y) = grid(middle)
        sent.append((name.isEmpty ? "the text" : name, middle, nil))
        return (tool, ["element": name.isEmpty ? "the text" : name + " button", "x": x, "y": y].merging(more) { $1 })
    }
}

@MainActor func run(_ words: String, _ steps: [Step]) async -> (ended: Agent.Phase?, moves: Int) {
    let agent = Agent()
    agent.settings.model = "script"
    var left = steps, ended: Agent.Phase?, moves = 0
    sent = []
    agent.executor.input.onPointer = { _ in moves += 1 }
    agent.asks.standIn = { _ in true }
    agent.onPhase = { phase in
        switch phase {
        case .completed, .finished, .failed: ended = phase
        default: break
        }
    }
    script.answer = { tools, result, _ in
        if tools == ["verdict"] { return ("verdict", ["effect": "none"]) }
        if tools == ["assess"] { return ("assess", ["evidence": "seen on the screen", "verdict": "supported"]) }
        if tools == ["reading"] { return ("reading", ["traits": [String]()]) }
        guard tools.contains("click") else { return ("answer", ["content": "None."]) }
        if let last = sent.indices.last, sent[last].was == nil { sent[last].was = pointer }
        if !result.isEmpty { print("  told: \(result.prefix(200).replacingOccurrences(of: "\n", with: " / "))") }
        return left.isEmpty ? ("answer", ["content": "Done"]) : left.removeFirst()()
    }
    agent.start(words)
    _ = await until(90) { ended != nil }
    await pause(0.5)
    print("  ended \(String(describing: ended)), \(moves) pointer moves, in the background: \(agent.executor.background?.name ?? "no")")
    return (ended, moves)
}
func checkPointer(_ name: String, _ count: Int) {
    check(sent.count == count, "\(name): \(sent.count) of \(count) controls were found")
    for one in sent {
        let off = one.was.map { hypot($0.x - one.to.x, $0.y - one.to.y) } ?? .infinity
        check(off < 4, "\(name): the pointer is on “\(one.what)” (\(off.isFinite ? "\(Int(off)) points off" : "never looked"))")
    }
}

// MARK: the checks

print("Accessibility \(AXIsProcessTrusted()), events \(CGPreflightPostEventAccess()), screen \(CGPreflightScreenCaptureAccess()), \(screen)")
print("Left on in the settings: \(Preferences.background)")
let file = out.appendingPathComponent("note.txt")
try? "Bread".write(to: file, atomically: true, encoding: .utf8)
let calculator = await open("com.apple.calculator", at: CGPoint(x: screen.width * 0.62, y: 120))
let editor = await open("com.apple.TextEdit", "'\(file.path)'", at: CGPoint(x: 60, y: 120))
CGWarpMouseCursorPosition(CGPoint(x: screen.midX, y: screen.maxY - 200))
sh("screencapture -x '\(out.path)/start.png'")

print("— another app, with the mouse")
check(front(editor), "TextEdit is in front")
let sum = await run(
    "Open Calculator and multiply 7 by 8.",
    [
        { ("open_app", ["name": "Calculator"]) }, click("7", in: calculator), click("Multiply", in: calculator), click("8", in: calculator),
        click("Equals", in: calculator),
    ])
check(front(calculator), "Calculator came to the front")
checkPointer("mouse", 4)
check(sum.moves > 20, "the pointer moves along a way: \(sum.moves) steps")
check(shown(calculator).contains("56"), "Calculator shows 56")

print("— the whole screen")
let pictures = (FileManager.default.enumerator(at: TaskLog.root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
    .filter { $0.pathExtension == "jpg" }
let sizes = pictures.compactMap { NSBitmapImageRep(data: (try? Data(contentsOf: $0)) ?? Data()) }.map { Double($0.pixelsWide) / Double($0.pixelsHigh) }
let shape = Double(screen.width / screen.height)
check(
    !sizes.isEmpty && sizes.allSatisfy { abs($0 - shape) < 0.02 },
    "each picture has the screen's shape \(shape): \(Set(sizes.map { ($0 * 100).rounded() / 100 }))")

print("— writing, dragging and scrolling")
_ = await run(
    "Add Milk to the note in TextEdit.",
    [{ ("open_app", ["name": "TextEdit"]) }, click("", in: editor, role: "AXTextArea", tool: "write", ["text": "\nMilk", "mode": "append"])])
check(front(editor), "TextEdit came to the front")
checkPointer("write", 1)
check(shown(editor).contains("Bread\nMilk"), "the note holds both lines")
let before = windows(editor).first.flatMap(AXRead.rect) ?? .zero
let title = grid(CGPoint(x: before.midX + 60, y: before.minY + 12)), there = grid(CGPoint(x: before.midX + 180, y: before.minY + 92))
_ = await run(
    "Move the TextEdit window to the right.",
    [{ ("drag_and_drop", ["element": "the title bar", "x1": title.0, "y1": title.1, "x2": there.0, "y2": there.1]) }])
let after = windows(editor).first.flatMap(AXRead.rect) ?? .zero
check(abs(after.minX - before.minX - 120) < 12 && abs(after.minY - before.minY - 80) < 12, "the window was dragged: \(before.origin) → \(after.origin)")
sh("screencapture -x '\(out.path)/end.png'")

print(failures == 0 ? "The mouse works." : "\(failures) checks failed.")
exit(failures == 0 ? 0 : 1)
