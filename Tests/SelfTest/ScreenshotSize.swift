import CoreGraphics
import Foundation
@testable import DiveKit

/// Hover → Screenshot Size: the pixels of each choice, on a Retina laptop and on a monitor with one pixel per point.
@MainActor func screenshotSizeChecks() {
    let laptop = CGSize(width: 1512, height: 982), monitor = CGSize(width: 1920, height: 1200), wide = CGSize(width: 2560, height: 1440)
    func sent(_ size: CGSize, _ perPoint: Double, _ maxWidth: Int) -> [Int] {
        let p = ScreenshotSize.pixels(size, perPoint: perPoint, maxWidth: maxWidth)
        return [p.width, p.height]
    }

    // The default is the size the click tests were run with: it must not move.
    check(ScreenshotSize.standard == 1920, "the size measured most accurate is the default")
    check(sent(laptop, 2, 1920) == [1512, 982], "the default sends a Retina laptop at one pixel per point: \(sent(laptop, 2, 1920))")
    check(sent(monitor, 1, 1920) == [1920, 1200], "and a 1920 monitor whole")
    check(sent(wide, 1, 1920) == [1920, 1080] && sent(wide, 2, 1920) == [1920, 1080], "a wider one is reduced to 1920")

    check(sent(laptop, 2, 1120) == [1120, 727] && sent(monitor, 1, 1120) == [1120, 700], "1120, as before H's sharper screenshots")
    check(sent(laptop, 2, 1440) == [1440, 935], "1440 on a laptop")

    // Before there was a choice: one pixel per point at most, up to the width. Nothing changes up to the default.
    var moved: [String] = []
    for width in stride(from: 1024, through: 6016, by: 32) {
        for maxWidth in [1120, 1280, 1440, 1600, 1920] {
            let scale = min(1, Double(maxWidth) / Double(width)), height = width * 10 / 16
            let before = [Int(Double(width) * scale), Int(Double(height) * scale)]
            for perPoint in [1.0, 2] where sent(CGSize(width: width, height: height), perPoint, maxWidth) != before { moved.append("\(width) at \(maxWidth)") }
        }
    }
    check(moved.isEmpty, "up to the default, pictures are the size they were: \(moved.prefix(3))")

    // Above the default, the pixels between two points count too.
    check(sent(laptop, 2, 2560) == [2560, 1662], "2560 uses the Retina pixels: \(sent(laptop, 2, 2560))")
    check(sent(monitor, 1, 2560) == [1920, 1200], "never more pixels than the display has")
    check(sent(laptop, 2, ScreenshotSize.native) == [3024, 1964], "native is every pixel of a Retina display")
    check(sent(monitor, 1, ScreenshotSize.native) == [1920, 1200] && sent(wide, 2, ScreenshotSize.native) == [5120, 2880], "and of any other")

    // Work in the Background: an app's own windows were always sent up to their Retina sharpness.
    let window = ScreenshotSize.pixels(CGSize(width: 800, height: 600), perPoint: 2, maxWidth: 1920, window: true)
    check(window.width == 1600 && window.height == 1200, "an app's windows keep their sharpness")
    let large = ScreenshotSize.pixels(CGSize(width: 1400, height: 700), perPoint: 2, maxWidth: 1120, window: true)
    check(large.width == 1120 && large.height == 560, "up to the chosen width")

    check(ScreenshotSize.valid(nil) == 1920 && ScreenshotSize.valid(-5) == 1920, "nothing usable saved: the default")
    check(ScreenshotSize.valid(0) == ScreenshotSize.native && ScreenshotSize.valid(1600) == 1600, "a width set by hand is kept")
    check(ScreenshotSize.valid(8) == ScreenshotSize.smallest, "but Holo must be able to read it")

    let menu = ScreenshotSize.choices(current: 1920)
    check(menu == [ScreenshotSize.native, 2560, 1920, 1440, 1120], "sharpest first: \(menu)")
    check(ScreenshotSize.choices(current: 1600) == [ScreenshotSize.native, 2560, 1920, 1600, 1440, 1120], "a width set by hand is in the menu too")
    check(ScreenshotSize.choices(current: 4000) == [ScreenshotSize.native, 4000, 2560, 1920, 1440, 1120], "in its place")
    check(menu.map(ScreenshotSize.title) == ["Native", "2560 pixels", "1920 pixels (recommended)", "1440 pixels", "1120 pixels"], "their names")

    // Saved, read again, and back to the default without a trace: a better default would then be followed.
    let saved = UserDefaults.standard.object(forKey: "maxWidth")
    defer { UserDefaults.standard.set(saved, forKey: "maxWidth") }
    Preferences.maxWidth = 1120
    check(Preferences.maxWidth == 1120 && Agent().settings.maxWidth == 1120, "the next Hover starts with the choice")
    Preferences.maxWidth = ScreenshotSize.native
    check(Preferences.maxWidth == ScreenshotSize.native, "native is kept")
    Preferences.maxWidth = 1920
    check(Preferences.maxWidth == 1920 && UserDefaults.standard.object(forKey: "maxWidth") == nil, "the default is not written down")

    // A live capture is not handed to a request that asked for another size.
    let stream = ScreenStream(display: 1, maxWidth: 1920)
    check(stream.fits(display: 1, app: nil, maxWidth: 1920), "the same capture goes on")
    check(!stream.fits(display: 1, app: nil, maxWidth: 1120), "another size starts a new one")
    check(!stream.fits(display: 2, app: nil, maxWidth: 1920) && !stream.fits(display: 1, app: 42, maxWidth: 1920), "so does another display or app")
}
