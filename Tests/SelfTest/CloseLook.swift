import AppKit
import Foundation
@testable import DiveKit

// A report that the task itself proves wrong: a click never made, a target looked for on one display only.
func claimChecks() {
    for said in [
        "Clicked the Rusty Lantern button successfully. The status bar shows \"2 green, 0 red\".", "I clicked the button.", "I've successfully clicked Save.",
        "Done, pressed the button.", "The Save button was clicked.", "The button has been successfully pressed.", "J'ai cliqué sur le bouton.",
    ] { check(ClaimCheck.saysClicked(said), "says that it clicked: \(said)") }
    for said in [
        "I have not clicked anything.", "I couldn't click the button.", "You already clicked it.", "The page opens once the button is clicked.",
        "I can click it for you.", "There are three buttons.", "The button is green.", "", "I was unable to find it, so nothing was clicked.",
    ] { check(!ClaimCheck.saysClicked(said), "says no such thing: \(said)") }
    // What the screen says is no report, and only a request to click can end in one.
    check(!ClaimCheck.saysClicked("The status line reads “The Close button was clicked.”"), "a quote")
    for asked in ["Click the Save button", "can you press Play?", "Please tap on Next", "Clique sur Suivant"] {
        check(ClaimCheck.asksToClick(asked), "asks for a click: \(asked)")
    }
    for asked in ["Read the status line verbatim", "Did you click Save?", "What does the page say?", "Is Save on this display?"] {
        check(!ClaimCheck.asksToClick(asked), "asks for none: \(asked)")
    }
    check(ClaimCheck.isOnOneDisplay("Is Save on this display?") && ClaimCheck.isOnOneDisplay("look at screen 2"), "one display is meant")
    check(!ClaimCheck.isOnOneDisplay("Click the Golden Bridge button") && !ClaimCheck.isOnOneDisplay("Clean my screen"), "any display will do")
    let left = CGRect(x: -1920, y: 0, width: 1920, height: 1000), box = CGRect(x: 500, y: 500, width: 50, height: 20)
    check(ClaimCheck.isBeside(box, CGPoint(x: -940, y: 510), on: left) && ClaimCheck.isBeside(box, CGPoint(x: -1050, y: 510), on: left), "its label")
    check(!ClaimCheck.isBeside(box, CGPoint(x: -1100, y: 510), on: left) && !ClaimCheck.isBeside(box, CGPoint(x: -940, y: 700), on: left), "another text")
    check(ClaimCheck.asksAboutThePast("Did you click the button?") && ClaimCheck.asksAboutThePast("what was clicked?"), "a question on what was done")
    check(!ClaimCheck.asksAboutThePast("Click the button") && !ClaimCheck.asksAboutThePast("Can you click Save?"), "a request")
    for said in [
        "I couldn't find the Desert Castle button.", "There is no Desert Castle button on the screen.", "The button is not visible on this display.",
        "I can’t see that button.", "I was not able to locate it.", "I did not find it.", "Je ne trouve pas ce bouton.", "The Save button isn't on the screen.",
    ] { check(ClaimCheck.saysMissing(said), "says that it is missing: \(said)") }
    for said in ["Clicked the Save button.", "You have no unread emails.", "There are no meetings today.", "I found it on the second display.", "Not done."] {
        check(!ClaimCheck.saysMissing(said), "nothing is missing: \(said)")
    }
    let one = ClaimCheck.otherDisplays(["display 3"]), two = ClaimCheck.otherDisplays(["display 1", "display 3"])
    check(one.contains("display 3 yet") && two.contains("display 1 or display 3"), "which: \(one) \(two)")
    // The screenshot is smaller than the display, and a page counts in points of the display.
    let wide = Frame(jpeg: Data(), pixelSize: CGSize(width: 1920, height: 804), bounds: CGRect(x: 0, y: 0, width: 3440, height: 1440), displayID: 1)
    check(Agent.unit(wide, clicks: .grid)?.contains("1 in x is 3.4 px of a page here, 1 in y is 1.4") == true, "\(Agent.unit(wide, clicks: .grid) ?? "")")
    check(Agent.unit(wide, clicks: .pixels) == nil, "a model that counts pixels needs no such thing")
    func click(_ x: Int, _ y: Int, _ element: String) -> PointerAction { PointerAction(name: "click", args: ["x": x, "y": y, "element": element])! }
    let first = click(500, 500, "Golden Bridge button (small black square)")
    check(click(503, 498, "Golden Bridge button, a bit to the right").retries(first), "another try")
    check(!click(503, 498, "Silver Pencil button").retries(first) && !click(700, 498, "Golden Bridge button").retries(first), "another button, another place")
}

/// A report of a click for a request to click, with nothing clicked: Holo is told once, and then the user hears that it did not happen.
@MainActor func unmadeClickChecks() async {
    func run(_ request: String, _ said: [String]) async -> (outcome: Agent.Outcome, told: [String]) {
        let agent = Agent()
        _ = agent.connect("offline")
        agent.executor.standIn = { _ in }
        agent.settings.maxSteps = 4
        let frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
        agent.pictures = { frame }
        nonisolated(unsafe) var step = 0
        nonisolated(unsafe) var told: [String] = []
        let outcome = await agent.workLoop(request, gen: 0, start: 0, gate: nil, initialFrame: frame, reading: .init(traits: [])) { history in
            told = history.compactMap(\.text)
            let words = said[min(step, said.count - 1)]
            step += 1
            return AsyncThrowingStream { stream in
                let arguments = String(decoding: try! JSONSerialization.data(withJSONObject: ["content": words]), as: UTF8.self)
                stream.yield(.toolCall(.init(id: "a\(step)", name: "answer", arguments: arguments)))
                stream.finish()
            }
        }
        return (outcome, told)
    }
    let twice = await run("Click the Rusty Lantern button", ["Clicked the Rusty Lantern button successfully."])
    check(twice.told.contains { $0.contains(ClaimCheck.notClicked) }, "Holo is told that it clicked nothing")
    if case .failed(let why) = twice.outcome { check(why == ClaimCheck.unproven, why) } else { check(false, "not a success: \(twice.outcome)") }
    let read = await run("Read the status line verbatim", ["The Close button was clicked."])
    check(!read.told.contains { $0.contains(ClaimCheck.notClicked) }, "a text that says so is read as it is")
    if case .answered = read.outcome {} else { check(false, "and is the answer: \(read.outcome)") }
}

// The closer look: what is looked at, and how its answer becomes a point of the screen.
func closeLookChecks() {
    check(CloseLook.isWanted(known: false, element: "Golden Bridge button (small black square)", missed: false), "small, and no app tells where it is")
    check(!CloseLook.isWanted(known: true, element: "tiny dot", missed: true), "the control is known: its middle needs no look")
    let play = "the Play button"
    check(!CloseLook.isWanted(known: false, element: play, missed: false) && CloseLook.isWanted(known: false, element: play, missed: true), "a miss")
    let display = CGRect(x: -1920, y: -1200, width: 1920, height: 1200)
    let middle = CloseLook.region(around: CGPoint(x: -1000, y: -600), in: display)
    check(middle == CGRect(x: -1120, y: -675, width: 240, height: 150), "around the point: \(middle)")
    for corner in [CGPoint(x: -1920, y: -1200), CGPoint(x: -1, y: -1), CGPoint(x: -3, y: -1199)] {
        let region = CloseLook.region(around: corner, in: display)
        check(display.contains(region) && region.size == CloseLook.area, "whole at the edge: \(region)")
    }
    let small = CGRect(x: 0, y: 0, width: 200, height: 100)
    check(CloseLook.region(around: CGPoint(x: 50, y: 50), in: small) == small, "a display smaller than that")
    check(CloseLook.read("found", ["x": 500, "y": 500], in: middle) == .at(CGPoint(x: -1000, y: -600)), "its middle")
    check(CloseLook.read("found", ["x": "0", "y": 1000], in: middle) == .at(CGPoint(x: -1120, y: -525)), "a number as text")
    check(CloseLook.read("not_found", [:], in: middle) == .absent, "not there")
    check(CloseLook.read("found", ["x": 5000, "y": 500], in: middle) == nil && CloseLook.read("found", [:], in: middle) == nil, "no place in the picture")
    check(CloseLook.read("click", ["x": 1, "y": 1], in: middle) == nil, "another tool")

    for times in 1...4 { check(CloseLook.absent("the dot", times: times).hasPrefix("✗ Not clicked"), "never clicked on a guess: \(times)") }
    check(CloseLook.absent("the dot", times: 3).contains("tell the user") && !CloseLook.absent("the dot", times: 1).contains("tell the user"), "an end to it")

    // A place that the app calls something else is not the target, even when it is no control that a witness follows.
    func click(on name: String, _ role: String, _ kind: AXTarget.Resolution.Kind) -> NativeClick {
        let element = AXElement(
            ref: AXUIElementCreateSystemWide(), role: role, subrole: "", name: name, frame: CGRect(x: 0, y: 0, width: 30, height: 30), pid: 1, enabled: true,
            actions: [kAXPressAction as String])
        return NativeClick(resolution: .init(kind: kind, element: element, ms: 0), witness: nil, correction: nil, blocked: false)
    }
    check(click(on: "Delete", "AXButton", .mismatch).isOther(than: "the tiny star"), "another control")
    check(click(on: "Delete", "AXGroup", .unnamed).isOther(than: "the tiny star"), "a group that can be pressed")
    check(!click(on: "", "AXGroup", .unnamed).isOther(than: "the tiny star"), "nothing is known there")
    check(!click(on: "Star", "AXButton", .named).isOther(than: "Star button, tiny"), "the one that was named")

    // A three point dot, on a display with two pixels per point, stays findable: it is enlarged, and at its place.
    let w = 480, h = 300
    let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: w, height: h))
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 360, y: h - 66, width: 6, height: 6))
    let data = CloseLook.enlarge(context.makeImage()!) ?? Data()
    check(ClickScale.size(ofJPEG: data).map { $0 == (960, 600) } == true, "enlarged: \(String(describing: ClickScale.size(ofJPEG: data)))")
    /// Where the middle of what is dark is, in thousandths of the picture.
    func dark(_ jpeg: Data) -> CGPoint? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)) != nil
        }
        var (x, y, n) = (0, 0, 0)
        for i in 0..<w * h where pixels[i * 4] < 100 { (x, y, n) = (x + i % w, y + i / w, n + 1) }
        guard drawn, n > 0 else { return nil }
        return CGPoint(x: (Double(x) / Double(n) + 0.5) / Double(w) * 1000, y: (Double(y) / Double(n) + 0.5) / Double(h) * 1000)
    }
    // The dot is at 363 of 480 and 63 of 300: Holo's answer for it leads back to the middle of the dot.
    let dot = dark(data) ?? .zero, region = CGRect(x: 100, y: 200, width: 240, height: 150)
    check(hypot(dot.x - 756.25, dot.y - 210) < 3, "it stays where it was: \(dot)")
    let back = CloseLook.point(dot.x, dot.y, in: region) ?? .zero
    check(hypot(back.x - 281.5, back.y - 231.5) < 0.6, "and leads back to it: \(back)")
    // The same place out of a picture of the whole display that has one pixel for two points.
    let whole = CGContext(
        data: nil, width: 480, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    whole.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    whole.fill(CGRect(x: 0, y: 0, width: 480, height: 300))
    whole.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    whole.fill(CGRect(x: 139, y: 300 - 117, width: 4, height: 3))
    let jpeg = ScreenCapture.encodeJPEG(whole.makeImage()!) ?? Data()
    let part = CloseLook.part(jpeg, of: CGRect(x: 0, y: 0, width: 960, height: 600), region: region).flatMap(dark) ?? .zero
    check(hypot(part.x - 758, part.y - 207) < 12, "the same place before the click: \(part)")
    let shown = CloseLook.messages("the dot", now: data, before: jpeg)
    if case .parts(let parts) = shown[1].content {
        check(parts.count == 3 && parts[0] == .jpeg(jpeg) && parts[1] == .jpeg(data), "the place before the last click comes first")
    } else {
        check(false, "pictures")
    }
}
