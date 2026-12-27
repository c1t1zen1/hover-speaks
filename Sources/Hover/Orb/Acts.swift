import AppKit
import DiveKit

/// The acts of the glass ball (`OrbStage`), with their images. A sheet is read when its act comes near, and only the last few stay.
@MainActor final class Acts {
    private var stage = OrbStage()
    private var sheets: [OrbAct: [CGImage]] = [:]
    private var reading: Set<OrbAct> = []
    private var order: [OrbAct] = []
    /// Since the user was last heard.
    private var silence = Double.infinity

    /// Windows does not read these images without a codec of its own: there, the ball plays no scene and the pointer is the drawn arrow.
    #if os(Windows)
        nonisolated static let available = false
    #else
        nonisolated static let available = true
    #endif

    init() { stage.shuffle() }

    var cuts: Int { stage.cuts }
    /// The image to show instead of the ball, if an act is on.
    var image: CGImage? { stage.act.flatMap { sheets[$0]?[stage.image] } }

    func tick(_ state: Sphere.State, hearing: Bool, _ dt: Double) {
        guard Self.available, !Motion.still else { return stage.leave() }
        silence = hearing ? 0 : silence + dt
        let wanted: OrbAct.Kind? =
            switch state {
            // The microphone can stay on all day: the act is for the voice.
            case .listening: silence < 2.5 ? .listening : nil
            case .thinking, .planning, .searching, .reading, .working, .writing, .saving: .working
            case .waiting, .asking, .done, .failed: nil
            }
        // The microphone is on: the user may speak.
        if state == .listening || wanted != nil { read(stage.next(wanted ?? .listening)) }
        stage.tick(dt, wanted: wanted, hurried: state != .waiting && wanted == nil) { sheets[$0] != nil }
    }

    private func read(_ act: OrbAct) {
        guard sheets[act] == nil, reading.insert(act).inserted else { return }
        Task {
            // An act that cannot be read stays in `reading`: it is not tried at every frame.
            guard let images = await Self.images(act.rawValue, count: OrbAct.count, columns: OrbAct.columns, side: OrbAct.side) else {
                return NSLog("Hover has no images for \(act.rawValue)")
            }
            reading.remove(act)
            sheets[act] = images
            order.append(act)
            if order.count > 3, let old = order.firstIndex(where: { $0 != stage.act }) { sheets[order.remove(at: old)] = nil }
        }
    }

    /// Away from the main thread. An image cut from a packed sheet would unpack all of it each time it is shown.
    nonisolated static func images(_ name: String, count: Int, columns: Int, side: Int) async -> [CGImage]? {
        guard available, let url = Bundle.main.url(forResource: name, withExtension: "heic", subdirectory: "Acts"),
            let data = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(data as CFData, nil),
            let packed = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let sheet = unpack(packed)
        else { return nil }
        var images: [CGImage] = []
        for i in 0..<count {
            let cell = CGRect(x: i % columns * side, y: i / columns * side, width: side, height: side)
            guard let image = sheet.cropping(to: cell).flatMap(unpack) else { return nil }
            images.append(image)
        }
        return images
    }

    /// A copy in memory, in the order the display takes without converting.
    private nonisolated static func unpack(_ image: CGImage) -> CGImage? {
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let page = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
        else { return nil }
        page.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return page.makeImage()
    }
}
