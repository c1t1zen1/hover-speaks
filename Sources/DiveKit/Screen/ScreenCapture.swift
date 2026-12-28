import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// One screenshot plus the mapping from the model's 0–1000 grid to Quartz points.
public struct Frame: Sendable {
    public let jpeg: Data
    public let pixelSize: CGSize
    /// The captured display in Quartz global points (top-left origin).
    public let bounds: CGRect
    public let displayID: CGDirectDisplayID

    public init(jpeg: Data, pixelSize: CGSize, bounds: CGRect, displayID: CGDirectDisplayID) {
        self.jpeg = jpeg; self.pixelSize = pixelSize; self.bounds = bounds; self.displayID = displayID
    }

    public func point(_ x: Double, _ y: Double) -> CGPoint {
        // To a twentieth of a point: a page cuts 640.997 down to 640, a whole pixel beside the middle that was meant.
        func whole(_ value: Double) -> Double { (value * 20).rounded() / 20 }
        return CGPoint(
            x: bounds.minX + whole(min(bounds.width - 1, bounds.width * x / 1000)), y: bounds.minY + whole(min(bounds.height - 1, bounds.height * y / 1000)))
    }

    /// The same place as `point` reads it, not the nearest of a thousand: on a wide display one unit is more than a tiny button's half.
    public func place(_ p: CGPoint) -> (x: Double, y: Double)? {
        guard bounds.contains(p) else { return nil }
        return ((p.x - bounds.minX) / bounds.width * 1000, (p.y - bounds.minY) / bounds.height * 1000)
    }

    /// A place as a command's "X,Y", with two decimals at most.
    static func written(_ place: (x: Double, y: Double)) -> String {
        func short(_ value: Double) -> String {
            let value = (value * 100).rounded() / 100
            return value == value.rounded() ? String(Int(value)) : String(value)
        }
        return short(place.x) + "," + short(place.y)
    }

    public func grid(_ p: CGPoint) -> (x: Int, y: Int)? {
        guard bounds.contains(p) else { return nil }
        return (
            Int(((p.x - bounds.minX) / bounds.width * 1000).rounded()),
            Int(((p.y - bounds.minY) / bounds.height * 1000).rounded())
        )
    }
}

public enum ScreenError: Error, LocalizedError {
    case permission, noDisplay, capture(String)
    public var errorDescription: String? {
        switch self {
        case .permission:
            return
                "Screen Recording is off for Hover. Turn it on in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen Hover."
        case .noDisplay: return "The display is no longer available."
        case .capture(let m): return "Screen capture failed: \(m)"
        }
    }
}

public enum ScreenCapture {
    /// Active displays in Quartz global points, main display first.
    public static func displays() -> [(id: CGDirectDisplayID, frame: CGRect)] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map { ($0, CGDisplayBounds($0)) }
            .sorted { ($0.id == CGMainDisplayID() ? 0 : 1, $0.frame.minX) < ($1.id == CGMainDisplayID() ? 0 : 1, $1.frame.minX) }
    }

    public static func displayUnderPointer() -> CGDirectDisplayID {
        let p = CGEvent(source: nil)?.location ?? .zero
        var id = CGMainDisplayID(), count: UInt32 = 0
        CGGetDisplaysWithPoint(p, 1, &id, &count)
        return count > 0 ? id : CGMainDisplayID()
    }

    /// Captures the display without what is hidden from Holo (`ScreenCover`) and Hover's own windows (HUD, cursor, panel).
    /// `maxWidth`: see `ScreenshotSize`. `perPoint`: at most this many pixels per point, instead of all that the display has.
    public static func capture(
        display id: CGDirectDisplayID, maxWidth: Int = 1440, perPoint: Double = .infinity, includeOwnWindows: Bool = false, pointer: Bool = true
    ) async throws -> Frame {
        guard CGPreflightScreenCaptureAccess() else { throw ScreenError.permission }
        for _ in 0..<3 {
            let (frame, cover) = try await shoot(display: id, maxWidth: maxWidth, perPoint: perPoint, includeOwnWindows: includeOwnWindows, pointer: pointer)
            // A browser can reach a hidden page while the picture is taken.
            if cover.protects(HiddenWindows.look()) { return frame }
        }
        throw ScreenError.capture("a hidden window keeps changing")
    }

    private static func shoot(
        display id: CGDirectDisplayID, maxWidth: Int, perPoint: Double, includeOwnWindows: Bool, pointer: Bool
    ) async throws -> (Frame, ScreenCover) {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) } catch {
            throw ScreenError.capture(error.localizedDescription)
        }
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw ScreenError.noDisplay }
        let cover = ScreenCover(display, of: content, hiding: HiddenWindows.look(), own: !includeOwnWindows)
        let config = SCStreamConfiguration()
        let size = CGSize(width: display.width, height: display.height)
        (config.width, config.height) = ScreenshotSize.pixels(size, perPoint: min(perPoint, Double(cover.filter.pointPixelScale)), maxWidth: maxWidth)
        config.showsCursor = pointer
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let image: CGImage
        do { image = try await SCScreenshotManager.captureImage(contentFilter: cover.filter, configuration: config) } catch {
            throw ScreenError.capture(error.localizedDescription)
        }
        guard let jpeg = encodeJPEG(image) else { throw ScreenError.capture("JPEG encoding failed") }
        let frame = Frame(
            jpeg: jpeg, pixelSize: CGSize(width: image.width, height: image.height),
            bounds: CGDisplayBounds(id), displayID: id)
        return (frame, cover)
    }

    public static func encodeJPEG(_ image: CGImage, quality: Double = 0.72) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
