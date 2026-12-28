import Foundation
@testable import DiveKit

// Which control a click goes to when several near it have the name Holo gave.
func controlChoiceChecks() {
    func box(_ x: CGFloat, _ y: CGFloat = 0, _ w: CGFloat = 40, _ h: CGFloat = 20) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
    func pick(_ frames: [CGRect], _ x: CGFloat, _ y: CGFloat = 10, harmless: Bool = true, all: Bool = true) -> Int? {
        ControlChoice.pick(frames, at: CGPoint(x: x, y: y), harmless: harmless, all: all)
    }
    check(pick([], 0) == nil, "nothing with that name")
    check(pick([box(100)], 0) == 0 && pick([box(100)], 0, harmless: false) == 0, "the only one of the window")
    check(pick([box(100)], 0, all: false) == nil, "the only one nearby may not be the only one: too far to be meant")
    check(pick([box(100)], 90, all: false) == 0, "close enough, it is the one")
    check(pick([box(100)], 90, harmless: false, all: false) == nil, "but never to send or delete")

    // Two “Edit” buttons.
    check(pick([box(100), box(400)], 90) == 0 && pick([box(400), box(100)], 90) == 1, "the one next to the point, whatever the order")
    check(pick([box(100), box(400)], 90, harmless: false) == nil, "two “Delete” buttons: no guess")
    check(pick([box(100), box(160)], 150) == nil, "half way between two: no guess")
    check(pick([box(100), box(150)], 145) == nil, "5 points from both")
    check(pick([box(100), box(170)], 142) == 0, "2 points from one, 28 from the other")
    check(pick([box(100), box(161)], 142) == nil, "the other one is not clearly further: 2 and 19")
    check(pick([box(100), box(230)], 160) == 0 && pick([box(100), box(212)], 160) == nil, "20 away: the next one has to be 60 away")
    check(pick([box(100), box(400)], 164) == 0 && pick([box(100), box(400)], 165) == nil, "not more than 24 points away")
    check(pick([box(100), box(100, 40), box(100, 80)], 90) == nil, "a list of rows with the same button: 10 and 32")
    check(pick([box(100), box(100, 60), box(100, 120)], 98) == 0, "rows far enough apart: 2 and 50")

    // One inside another with the same name is one target.
    let row = box(0, 0, 400, 40), button = box(300, 10)
    check(pick([row, button], 200) == 1 && pick([button, row], 200) == 0, "the button in a row called the same")
    check(pick([row, button], 200, harmless: false) == nil, "not for what has an effect")
    check(pick([button, button], 290) == 1, "a link and what fills it: the inner one, which comes later")
    check(pick([row, button, box(300, 200)], 290) == 1, "and another one further down")
    check(pick([box(0, 0, 0, 0), box(100)], 90) == 1, "a control without a size is no target")
    check(pick([box(.nan), box(100)], 90) == 1, "nor one whose place cannot be read")

    // The middle of a control: the surest place to click it.
    func centres(_ role: String, _ w: CGFloat, _ h: CGFloat, named: Bool = true) -> Bool {
        ControlChoice.centres(role, CGSize(width: w, height: h), named: named)
    }
    check(centres("AXButton", 3, 3) && centres("AXButton", 3, 3, named: false), "a tiny button, whatever it is called")
    check(centres("AXButton", 120, 32) && centres("AXCheckBox", 16, 16) && centres("AXLink", 90, 18), "what Holo named")
    check(!centres("AXButton", 120, 32, named: false), "a wide one with another name may hold what Holo aims at")
    check(!centres("AXButton", 900, 60) && !centres("AXButton", 200, 200), "not a whole card or row")
    for role in ["AXTextField", "AXTextArea", "AXSlider", "AXCell", "AXRow", "AXWebArea", "AXGroup", "AXComboBox", "AXIncrementor", "AXScrollBar"] {
        check(!centres(role, 20, 20), "in \(role) the place matters")
    }
    check(!centres("AXButton", .nan, 3) && !centres("AXButton", 0, 0), "a size that cannot be read")

    // The place itself, not the nearest of a thousand: on a wide display one unit is more than half of a tiny button.
    let wide = Frame(jpeg: Data(), pixelSize: CGSize(width: 1920, height: 1080), bounds: CGRect(x: -3440, y: 100, width: 3440, height: 1440), displayID: 7)
    for p in [CGPoint(x: -3200.5, y: 101.5), CGPoint(x: -1, y: 1400), CGPoint(x: -1719.25, y: 820.75)] {
        guard let place = wide.place(p) else { check(false, "on the display"); continue }
        let line = Agent.retarget("click 1,1", to: Frame.written(place)), back = Agent.clickPoint(line, frame: wide) ?? .zero
        check(hypot(back.x - p.x, back.y - p.y) < 0.05, "\(p) comes back as \(back) from “\(line)”")
        guard let whole = wide.grid(p) else { check(false, "on the grid"); continue }
        check(hypot(wide.point(Double(whole.x), Double(whole.y)).x - p.x, 0) < 1.73, "whole units are only near")
    }
    check(wide.place(CGPoint(x: 5, y: 200)) == nil, "another display")
    let told = LineResult(line: "doubleclick 654.38,841.5 shift", ok: true, note: "at 2.5 s").description
    check(told == "✓ doubleclick 654,842 shift → at 2.5 s", "Holo reads whole numbers: \(told)")
    let huge = "click 99999999999999999999,2"
    check(LineResult(line: huge, ok: false, note: nil).description == "✗ " + huge, "a number that is no place is told as it is")
    check(LineResult(line: "type 1.25,2.5", ok: false, note: nil).description == "✗ type 1.25,2.5", "only of a click")
    // What is written with two decimals is the same whole or half point again, never a hair before it.
    for i in 0..<400 {
        let p = CGPoint(x: wide.bounds.minX + Double(i) * 4.5, y: wide.bounds.minY + Double(i) * 2.5)
        let place = wide.place(p).map(Frame.written) ?? "", back = Agent.clickPoint("click " + place, frame: wide) ?? .zero
        check(back == p, "\(p) is clicked at \(back)")
    }
    check(Frame.written((500, 20.004)) == "500,20" && Frame.written((0.126, 999.5)) == "0.13,999.5", "short when it can be")

    for name in ["Close", "Close tab button", "the X in the corner", "×", "Quit", "Annuler", "Schließen", "Réduire", "Stop sharing"] {
        check(ControlChoice.closes(name), "\(name) closes or leaves something")
    }
    for name in ["Edit", "Preview", "Closet", "Weekend", "Next page", "Export", ""] { check(!ControlChoice.closes(name), "\(name) does not") }

    check(ControlChoice.places([]) == nil && ControlChoice.places(["312,440"]) == nil, "nothing to choose from")
    check(
        ControlChoice.places(["312,440", "312,520"])
            == "Nothing clicked: 2 controls here have that name, at 312,440 and 312,520. Click the one you mean, at its own place.",
        "Holo is told where each one is")
    let nine = ControlChoice.places((1...9).map { "\($0),\($0)" }) ?? ""
    check(nine.contains("9 controls") && nine.contains("8,8…") && !nine.contains("9,9"), "one more than are listed: \(nine)")
    let many = ControlChoice.places((1...12).map { "\($0),\($0)" }) ?? ""
    check(many.contains("12 controls") && many.contains("8,8") && !many.contains("9,9"), "the first eight: \(many)")
}
