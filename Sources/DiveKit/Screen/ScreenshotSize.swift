import CoreGraphics
import Foundation

/// How large the screenshots sent to Holo are (Hover → Screenshot Size, `maxWidth`): the largest width, in pixels.
///
/// Up to the default, a display is sent at one pixel per point at most: this is what the click tests were run with, so a Retina laptop
/// 1512 points wide is sent at 1512. A larger choice uses the display's own pixels, up to that width or all of them (`native`).
public enum ScreenshotSize {
    /// Measured most accurate (docs/development.md, “Sharp screenshots”).
    public static let standard = 1920
    /// Every pixel of the display.
    public static let native = 0
    /// Below this, Holo reads nothing.
    static let smallest = 320

    /// The menu, sharpest first. A width set with `defaults write` is in it too, so that the menu always shows the one in use.
    public static func choices(current: Int) -> [Int] {
        let widths = Set([2560, standard, 1440, 1120] + (current == native ? [] : [current]))
        return [native] + widths.sorted(by: >)
    }

    public static func title(_ maxWidth: Int) -> String {
        switch maxWidth {
        case native: "Native"
        case standard: "\(standard) pixels (recommended)"
        default: "\(maxWidth) pixels"
        }
    }

    /// What was saved, or the default when it cannot be used.
    static func valid(_ saved: Int?) -> Int {
        guard let saved, saved >= 0 else { return standard }
        return saved == native ? native : max(smallest, saved)
    }

    /// The pixels of a picture of `size` points, never more than there are on the display (`perPoint`: 2 on a Retina one).
    /// `window`: an app's own windows (Work in the Background), always sent up to their full sharpness.
    static func pixels(_ size: CGSize, perPoint: Double, maxWidth: Int, window: Bool = false) -> (width: Int, height: Int) {
        let sharpest = window || maxWidth == native || maxWidth > standard ? perPoint : 1
        let scale = maxWidth == native ? sharpest : min(sharpest, Double(maxWidth) / Double(size.width))
        return (Int(Double(size.width) * scale), Int(Double(size.height) * scale))
    }
}
