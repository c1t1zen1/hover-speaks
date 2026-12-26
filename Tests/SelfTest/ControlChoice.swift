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
