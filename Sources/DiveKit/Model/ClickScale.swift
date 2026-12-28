import Foundation

/// The scale in which a model gives the places of a screenshot. Hover asks for its 0–1000 grid; some models keep their own
/// habit and count in the picture's pixels, or from 0 to 1 across it. The Model page finds out which, and the client puts
/// the points of each call on the grid, so that everything after it reads one scale.
public enum ClickScale: String, Sendable {
    case grid, pixels, unit

    /// The tools whose x, y, x1… are places on the screenshot, each with the arguments that hold more of them. Diagram's
    /// are places on its drawing, so it is not here.
    static let places: [String: [String]] = [
        "click": [], "double_click": [], "right_click": [], "write": [], "edit_text": [], "scroll": [], "scroll_to_end": [], "center": [],
        "zoom": [], "move_to": [], "hover": [], "point_at": [], "drag_and_drop": [], "drag": [], "copy_region": [], "found": [],
        "watch": ["zone"], "reflex": ["zone", "things"],
    ]

    // MARK: points on the grid

    /// A number of this scale on the grid, along a side of the picture. Nil: pixels of a picture of unknown size.
    func grid(_ value: Double, side: Int?) -> Double? {
        switch self {
        case .grid: value
        case .unit: value * 1000
        case .pixels: side.map { value / Double($0) * 1000 }
        }
    }

    /// A place on the grid in this scale's own numbers: how a model that counts this way is told of it. It may use them in its next call.
    /// `picture`: the size of the screenshot; without one, as on the grid.
    func shown(_ x: Double, _ y: Double, picture: CGSize) -> String {
        func whole(_ value: Double) -> String { value.isFinite && abs(value) < 1e9 ? String(Int(value.rounded())) : "?" }
        switch self {
        case .unit: return String(format: "%.3f,%.3f", x / 1000, y / 1000)
        case .pixels where picture.width > 0 && picture.height > 0: return whole(x * picture.width / 1000) + "," + whole(y * picture.height / 1000)
        case .grid, .pixels: return whole(x) + "," + whole(y)
        }
    }

    /// The arguments of a call with their points on the grid; nil when they stay as written. `picture`: the size of the
    /// screenshot the model saw.
    func onGrid(_ arguments: String, tool: String, picture: (width: Int, height: Int)?) -> String? {
        guard self != .grid, let inside = Self.places[tool], var args = Self.object(arguments) else { return nil }
        let width = picture?.width, height = picture?.height
        var changed = false
        func placed(_ object: [String: Any]) -> [String: Any] {
            var object = object
            for (key, side) in [("x", width), ("y", height), ("x1", width), ("y1", height), ("x2", width), ("y2", height)] {
                guard let value = Self.number(object[key]) else { continue }
                if let point = grid(value, side: side) {
                    guard abs(point) < 1e9 else { continue }  // no number, or an absurd one: it is refused as written
                    object[key] = Int(point.rounded())
                } else {
                    object[key] = nil  // it cannot be trusted: the tool says that it needs one
                }
                changed = true
            }
            return object
        }
        /// A box or a thing, also when written as text.
        func box(_ value: Any) -> Any { (value as? [String: Any] ?? (value as? String).flatMap(Self.object)).map(placed) ?? value }
        args = placed(args)
        for name in inside {
            guard let value = args[name] else { continue }
            args[name] = (value as? [Any]).map { $0.map(box) } ?? box(value)
        }
        // Without its click, a write would type wherever the cursor is: it goes without its words, and is refused.
        if changed && self == .pixels && picture == nil && ["write", "edit_text"].contains(tool) { args["text"] = nil }
        guard changed, let data = try? JSONSerialization.data(withJSONObject: args, options: .sortedKeys) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    /// A number as a model writes it, also as text.
    static func number(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        return (value as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    // MARK: the screenshot's size

    /// The size of the last picture among a request's messages: the screen as the model saw it. Nil: none, or no JPEG.
    static func screenSize(in body: [String: Any]) -> (width: Int, height: Int)? {
        let parts = (body["messages"] as? [[String: Any]] ?? []).flatMap { $0["content"] as? [[String: Any]] ?? [] }
        guard let url = parts.compactMap({ ($0["image_url"] as? [String: Any])?["url"] as? String }).last,
            let comma = url.firstIndex(of: ","), let data = Data(base64Encoded: String(url[url.index(after: comma)...]))
        else { return nil }
        return size(ofJPEG: data)
    }

    /// A JPEG's size, from its frame header. The segments before it are stepped over, not searched: a thumbnail inside one
    /// has a frame header of its own.
    static func size(ofJPEG data: Data) -> (width: Int, height: Int)? {
        let bytes = [UInt8](data)
        guard bytes.starts(with: [0xFF, 0xD8]) else { return nil }
        var at = 2
        while at + 3 < bytes.count, bytes[at] == 0xFF {
            let marker = bytes[at + 1]
            switch marker {
            case 0xFF: at += 1  // padding
            case 0x01, 0xD0...0xD9: at += 2  // a marker without a segment
            case 0xC0...0xCF where ![0xC4, 0xC8, 0xCC].contains(marker):  // a frame: not the tables, nor the reserved one
                guard at + 8 < bytes.count else { return nil }
                let height = Int(bytes[at + 5]) << 8 | Int(bytes[at + 6]), width = Int(bytes[at + 7]) << 8 | Int(bytes[at + 8])
                return width > 0 && height > 0 ? (width, height) : nil
            default: at += 2 + (Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]))
            }
        }
        return nil
    }

    // MARK: the test picture

    /// Light grey with a red and a blue square: what a model is asked to click on.
    static let testPicture = """
        iVBORw0KGgoAAAANSUhEUgAABGAAAAK8CAMAAACX/Dn1AAAACVBMVEXm5ubXHh4eRtcngao8AAAEIElEQVR42u3UoQ0AAAjAMOD/o/E4EgSiPWFiEQAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMOUxRQGDAQwGMBiDAQwGMBjAYAwGMBjAYACDMRjAYACDAQzGYACDAQwGMBiDAQwG\
        MBjAYAwGMBjAYACDMRjAYACDAQzGYACDAQwGwGAAgwEMxmAAgwEMBjAYgwEMBjAYwGAMBjAYwGAAgzEYwGAAgwEMxmAAgwEMBjAYgwEMBjAYwGAMBjAYwGAAgzEYwGAAgwEMxmAA\
        gwEMBsBgAIMBDMZgAIMBDAYwGIMBDAYwGMBgDAYwGMBgAIMxGMBgAIMBDMZgAIMBDAYwGIMBDAYwGMBgDAYwGMBgAIMxGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAXqtjigIGAxgMYDAGAxgMYDCAwRgMYDCAwQAGYzCAwQAG\
        AxiMwQAGAxgMYDAGAxgMYDCAwRgMYDCAwQAGYzCAwQAGAxiMwQAGAxgMgMEABgMYjMEABgMYDGAwBgMYDGAwgMEYDGAwgMEABmMwgMEABgMYjMEABgMYDGAwBgMYDGAwgMEYDGAw\
        gMEABmMwgMEABgMYjMEABgMYDIDBAAYDGIzBAAYDGAxgMAYDGAxgMIDBGAxgMIDBAAZjMIDBAAYDGIzBAAYDGAxgMAYDGAxgMIDBGAxgMIDBAAZjMAAAAAAAAAAAAAAAAAAAAAAA\
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACsNJCQSwGNFU2g\
        AAAAAElFTkSuQmCC
        """
    static let testSize = (width: 1120, height: 700)
    /// The middle of each square in pixels, in the order they are asked for.
    static let targets: [(colour: String, x: Double, y: Double)] = [("red", 980, 105), ("blue", 196, 560)]
    static let squareWidth = 80.0
    /// A click this far outside its square still counts.
    static let margin = 10.0

    /// The scale under which every answer, in the order of the squares, lands in its square. Nil: there is none.
    static func read(_ answers: [(x: Double, y: Double)]) -> ClickScale? {
        guard answers.count == targets.count else { return nil }
        func lands(_ value: Double, _ scale: ClickScale, side: Int, at target: Double) -> Bool {
            scale.grid(value, side: side).map { abs($0 * Double(side) / 1000 - target) <= squareWidth / 2 + margin } ?? false
        }
        return [ClickScale.grid, .pixels, .unit].first { scale in
            zip(answers, targets).allSatisfy { answer, target in
                lands(answer.x, scale, side: testSize.width, at: target.x) && lands(answer.y, scale, side: testSize.height, at: target.y)
            }
        }
    }
}
