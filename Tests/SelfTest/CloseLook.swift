import CoreGraphics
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
    let wide = Frame(jpeg: Data(), pixelSize: CGSize(width: 1920, height: 1200), bounds: CGRect(x: 0, y: 0, width: 1920, height: 1200), displayID: 1)
    check(Agent.unit(wide, clicks: .grid)?.contains("1 in x is 1.9 pixels here, 1 in y is 1.2") == true, "\(Agent.unit(wide, clicks: .grid) ?? "")")
    check(Agent.unit(wide, clicks: .pixels) == nil, "a model that counts pixels needs no such thing")
    func click(_ x: Int, _ y: Int, _ element: String) -> PointerAction { PointerAction(name: "click", args: ["x": x, "y": y, "element": element])! }
    let first = click(500, 500, "Golden Bridge button (small black square)")
    check(click(503, 498, "Golden Bridge button, a bit to the right").retries(first), "another try")
    check(!click(503, 498, "Silver Pencil button").retries(first) && !click(700, 498, "Golden Bridge button").retries(first), "another button, another place")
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
    let shown = CloseLook.messages("the dot", now: data, before: data)
    if case .parts(let parts) = shown[1].content { check(parts.count == 3, "the place before the last click comes first") } else { check(false, "pictures") }
}
