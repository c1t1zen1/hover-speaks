import Foundation
@testable import DiveKit

/// Where a provider's model clicks: the scale the test picture shows, a screenshot's size, and its points put on the grid.
func clickScaleChecks() {
    // What a model of each habit answers for the red square, then for the blue one.
    let grid = [(875.0, 150.0), (175.0, 800.0)], pixels = [(980.0, 105.0), (196.0, 560.0)], unit = [(0.875, 0.15), (0.175, 0.8)]
    for (answers, scale) in [(grid, ClickScale.grid), (pixels, .pixels), (unit, .unit)] {
        check(ClickScale.read(answers) == scale, "the middle of each square is \(scale): \(String(describing: ClickScale.read(answers)))")
    }
    check(ClickScale.read([(1028, 58), (148, 607)]) == .pixels, "a click up to 10 px outside its square counts")
    for answers in [
        [(1033, 105), (196, 560)], [(980, 105), (196, 615)], [(175, 800), (875, 150)], [(196, 560), (980, 105)], [(980, 105), (175, 800)],
        [(150, 875), (800, 175)], [(875, 150), (500, 500)], [(875, 150)], [], [(Double.nan, 150), (175, 800)],
    ] as [[(Double, Double)]] {
        check(ClickScale.read(answers) == nil, "no one scale puts these in their squares: \(answers)")
    }
    let picture = Data(base64Encoded: ClickScale.testPicture) ?? Data()
    let header = [UInt8](picture.prefix(24))
    check(
        header.count == 24 && header.starts(with: [0x89, 0x50, 0x4E, 0x47]) && Array(header[16..<24]) == [0, 0, 0x04, 0x60, 0, 0, 0x02, 0xBC]
            && picture.count < 3000, "the test picture is a small PNG of 1120 × 700: \(picture.count) bytes")

    jpegSizeChecks()
    onGridChecks()
    shownChecks()
}

/// A place that Hover writes for the model, and what comes of it when the model copies it.
private func shownChecks() {
    let size = CGSize(width: 1120, height: 727)
    check(ClickScale.grid.shown(499.6, 1000, picture: size) == "500,1000", "the grid's own numbers")
    check(ClickScale.pixels.shown(500, 1000, picture: size) == "560,727", "pixels of the screenshot")
    check(ClickScale.unit.shown(500, 1000, picture: size) == "0.500,1.000", "from 0 to 1")
    check(ClickScale.pixels.shown(500, 40, picture: .zero) == "500,40", "without a screenshot, the grid")
    check(ClickScale.pixels.shown(.nan, .infinity, picture: size) == "?,?", "what is no number does not crash")
    for scale in [ClickScale.grid, .pixels, .unit] {
        for x in stride(from: 0.0, through: 1000, by: 37) {
            let words = scale.shown(x, 1000 - x, picture: size).split(separator: ",")
            let arguments = "{\"x\": \(words[0]), \"y\": \(words[1])}"
            let back = scale.onGrid(arguments, tool: "click", picture: (1120, 727)) ?? arguments
            let point = (try? JSONSerialization.jsonObject(with: Data(back.utf8))) as? [String: Any]
            let at = (ClickScale.number(point?["x"]) ?? -1, ClickScale.number(point?["y"]) ?? -1)
            check(abs(at.0 - x) <= 1 && abs(at.1 - (1000 - x)) <= 1, "copied in \(scale), \(words) comes back to \(x),\(1000 - x): \(at)")
        }
    }
}

/// The headers of a JPEG: the segments given, then a frame header for this size.
func jpegHeaders(_ width: Int, _ height: Int, frame: UInt8 = 0xC0, after segments: [UInt8] = []) -> Data {
    let size = [UInt8(height >> 8), UInt8(height & 255), UInt8(width >> 8), UInt8(width & 255)]
    return Data([0xFF, 0xD8] + segments + [0xFF, frame, 0, 17, 8] + size + [3, 1, 34, 0, 2, 17, 1, 3, 17, 1])
}

private func jpegSizeChecks() {
    func segment(_ marker: UInt8, _ body: [UInt8]) -> [UInt8] { [0xFF, marker, UInt8((body.count + 2) >> 8), UInt8((body.count + 2) & 255)] + body }
    func size(_ data: Data) -> [Int] { ClickScale.size(ofJPEG: data).map { [$0.width, $0.height] } ?? [] }
    for frame in [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC7, 0xC9, 0xCF] as [UInt8] {
        check(size(jpegHeaders(1120, 727, frame: frame)) == [1120, 727], "the frame header \(frame) says the size")
    }
    // A thumbnail inside another segment has a frame header of its own; tables come under markers that look like one.
    let thumbnail = segment(0xE1, [UInt8](jpegHeaders(160, 104)))
    let tables = segment(0xC4, [0, 1, 2, 3, 4, 5, 6, 7]) + segment(0xC8, [1, 2]) + segment(0xCC, [1, 2, 3, 4, 5, 6])
    let full = jpegHeaders(1120, 727, after: segment(0xE0, [UInt8](repeating: 0, count: 14)) + thumbnail + tables + [0xFF, 0xFF])
    check(size(full) == [1120, 727], "segments are skipped, not searched: \(size(full))")
    check(size((Data([0]) + full).dropFirst()) == [1120, 727], "also in a slice of other data")
    for length in 0..<full.count {
        let cut = size(full.prefix(length))
        check(cut.isEmpty || cut == [1120, 727], "cut off after \(length) bytes: no size, or the right one: \(cut)")
    }
    for bytes in [
        [], [0xFF, 0xD8], [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], [0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0xFF, 0xC0, 0, 17, 8, 0, 1, 0, 1],
        [0xFF, 0xD8, 0xFF, 0xDA, 0, 2, 0x12, 0x34, 0x56], [0xFF, 0xD8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
    ] as [[UInt8]] {
        check(ClickScale.size(ofJPEG: Data(bytes)) == nil, "no size here: \(bytes)")
    }
    check(ClickScale.size(ofJPEG: jpegHeaders(0, 727)) == nil, "a size of nothing is none")

    // The screenshot the model saw is the last picture of the request.
    func message(_ pictures: [Data]) -> [String: Any] {
        let parts = pictures.map { ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]] as [String: Any] }
        return ["role": "user", "content": parts + [["type": "text", "text": "What now?"]]]
    }
    func seen(_ messages: [[String: Any]]) -> [Int] { ClickScale.screenSize(in: ["messages": messages]).map { [$0.width, $0.height] } ?? [] }
    let earlier = message([jpegHeaders(480, 312)]), said: [String: Any] = ["role": "assistant", "content": NSNull()]
    let spoken: [String: Any] = ["role": "system", "content": "…"]
    check(seen([spoken, earlier, said, message([jpegHeaders(1120, 727)]), said]) == [1120, 727], "the newest screenshot")
    check(seen([spoken, said]) == [] && seen([]) == [] && ClickScale.screenSize(in: [:]) == nil, "no picture")
    check(seen([earlier, message([Data([1, 2, 3])])]) == [], "an earlier picture does not stand in for one that cannot be read")
}

private func onGridChecks() {
    func object(_ text: String?) -> NSDictionary? {
        text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? NSDictionary
    }
    func moved(_ scale: ClickScale, _ tool: String, _ arguments: String, _ expected: String, _ picture: (width: Int, height: Int)? = (1120, 700)) {
        let out = scale.onGrid(arguments, tool: tool, picture: picture)
        check(object(out) == object(expected), "\(tool) in \(scale): \(arguments) → \(out ?? "as written") (expected \(expected))")
    }
    func same(_ scale: ClickScale, _ tool: String, _ arguments: String, _ picture: (width: Int, height: Int)? = (1120, 700)) {
        let out = scale.onGrid(arguments, tool: tool, picture: picture)
        check(out == nil, "\(tool) in \(scale) stays as written: \(arguments) → \(out ?? "")")
    }
    moved(.pixels, "click", #"{"element":"Send","x":560,"y":350,"hold":"cmd"}"#, #"{"element":"Send","x":500,"y":500,"hold":"cmd"}"#)
    moved(.pixels, "double_click", #"{"x":"560","y":" 350.0 "}"#, #"{"x":500,"y":500}"#)
    moved(.pixels, "right_click", #"{"x":1,"y":1}"#, #"{"x":1,"y":1}"#)
    moved(.pixels, "move_to", #"{"x":1320,"y":-20}"#, #"{"x":1179,"y":-29}"#)
    moved(.pixels, "drag_and_drop", #"{"x1":112,"y1":70,"x2":1008,"y2":630}"#, #"{"x1":100,"y1":100,"x2":900,"y2":900}"#)
    moved(.pixels, "found", #"{"x1":0,"y1":0,"x2":1120,"y2":700}"#, #"{"x1":0,"y1":0,"x2":1000,"y2":1000}"#)
    for tool in ["write", "edit_text", "scroll", "scroll_to_end", "center", "zoom", "point_at", "hover"] {
        moved(.pixels, tool, #"{"text":"a","x":560,"y":350}"#, #"{"text":"a","x":500,"y":500}"#)
    }
    moved(.pixels, "write", #"{"text":"{\"x\": 560}","x":560,"y":350,"submit":true}"#, #"{"text":"{\"x\": 560}","x":500,"y":500,"submit":true}"#)
    moved(.unit, "click", #"{"element":"Send","x":0.5,"y":"0.25"}"#, #"{"element":"Send","x":500,"y":250}"#, nil)
    moved(.unit, "drag", #"{"x1":0,"y1":1,"x2":0.0014,"y2":0.9996}"#, #"{"x1":0,"y1":1000,"x2":1,"y2":1000}"#)

    // Boxes inside the arguments, also written as text.
    let zone = #"{"x1":112,"y1":70,"x2":560,"y2":350}"#, gridZone = #"{"x1":100,"y1":100,"x2":500,"y2":500}"#
    moved(.pixels, "watch", #"{"until":"still","zone":\#(zone)}"#, #"{"until":"still","zone":\#(gridZone)}"#)
    moved(.pixels, "watch", #"{"until":"still","zone":"{\"x1\":112,\"y1\":70,\"x2\":560,\"y2\":350}"}"#, #"{"until":"still","zone":\#(gridZone)}"#)
    moved(.pixels, "watch", #"{"until":"changes","x1":112,"y1":70,"x2":560,"y2":350}"#, #"{"until":"changes","x1":100,"y1":100,"x2":500,"y2":500}"#)
    let thing = #""{\"name\":\"exit\",\"x\":448,\"y\":280}""#
    moved(
        .pixels, "reflex", #"{"zone":\#(zone),"things":[{"name":"me","x":224,"y":140},\#(thing)],"code":"return see.me.x > 50 ? 'up' : null"}"#,
        #"{"zone":\#(gridZone),"things":[{"name":"me","x":200,"y":200},{"name":"exit","x":400,"y":400}],"code":"return see.me.x > 50 ? 'up' : null"}"#)

    let click = #"{"element":"Send","x":560,"y":350}"#
    same(.grid, "click", click)
    same(.pixels, "diagram", #"{"nodes":[{"id":"n1","x":10,"y":20,"w":30,"h":40}]}"#)
    same(.unit, "diagram", #"{"nodes":[{"id":"n1","x":10,"y":20,"w":30,"h":40}]}"#)
    same(.pixels, "open_app", #"{"name":"Safari","x":560}"#)
    same(.pixels, "scroll", #"{"direction":"down","amount":5}"#)
    same(.pixels, "write", #"{"text":"a","submit":true}"#, nil)
    same(.pixels, "click", #"{"x":560,"y""#)
    same(.pixels, "click", #"{"x":"nan","y":1e300}"#)

    // A point in pixels of a picture of unknown size cannot be trusted: it goes, and nothing is typed without its click.
    moved(.pixels, "click", click, #"{"element":"Send"}"#, nil)
    moved(.pixels, "drag_and_drop", #"{"x1":1,"y1":2,"x2":3,"y2":4}"#, "{}", nil)
    moved(.pixels, "reflex", #"{"zone":\#(zone),"things":[{"name":"me","x":224,"y":140}]}"#, #"{"zone":{},"things":[{"name":"me"}]}"#, nil)
    moved(.pixels, "write", #"{"text":"hi","x":5,"y":6,"submit":true}"#, #"{"submit":true}"#, nil)
    moved(.pixels, "edit_text", #"{"part":"last_sentence","text":"","x":5,"y":6}"#, #"{"part":"last_sentence"}"#, nil)
}

/// The tools whose points `ClickScale.places` does not tell as their schema does: a point, or a box or list that holds some.
func undecidedPoints(_ tools: [[String: Any]]) -> [String] {
    let keys: Set<String> = ["x", "y", "x1", "y1", "x2", "y2"]
    func holds(_ schema: Any) -> Bool {
        if let list = schema as? [Any] { return list.contains(where: holds) }
        guard let object = schema as? [String: Any] else { return false }
        if let properties = object["properties"] as? [String: Any], !keys.isDisjoint(with: properties.keys) { return true }
        return object.values.contains(where: holds)
    }
    return tools.compactMap { tool in
        let function = tool["function"] as? [String: Any] ?? [:]
        let properties = (function["parameters"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
        let inside = Set(properties.filter { !keys.contains($0.key) && holds($0.value) }.keys)
        let points = !keys.isDisjoint(with: properties.keys) || !inside.isEmpty
        let name = function["name"] as? String ?? "?"
        return (points ? Set(ClickScale.places[name] ?? ["not listed"]) == inside : ClickScale.places[name] == nil) ? nil : name
    }
}

/// The tools every request can carry: each one's points are listed, and a point off the screenshot is refused.
func clickScaleToolChecks() {
    check(
        undecidedPoints(HoloTools.schemas).isEmpty,
        "say in ClickScale.places whether these tools' points are on the screenshot: \(undecidedPoints(HoloTools.schemas))")

    let send = HoloTools.translate(name: "click", args: ["element": "Send", "x": 1320, "y": 400])
    check(
        send.error == "x and y go from 0 to 1000 across the screenshot; 1320,400 is not on it." && send.lines.isEmpty && send.risky == nil,
        "the model is told, nothing is clicked: \(send.error ?? String(describing: send.lines))")
    for (name, args) in [
        ("double_click", ["x": 500, "y": 1011]), ("right_click", ["x": -11, "y": 5]), ("write", ["text": "a", "x": 1320, "y": 40]),
        ("edit_text", ["find": "a", "text": "b", "x": 40, "y": -40]), ("center", ["x": 500, "y": 1500]), ("zoom", ["x": 2000, "y": 5, "direction": "in"]),
        ("scroll", ["x": 500, "y": 1400, "direction": "down"]), ("drag_and_drop", ["x1": 10, "y1": 20, "x2": 1320, "y2": 40]),
        ("drag", ["x1": -200, "y1": 20, "x2": 30, "y2": 40]), ("move_to", ["x": 1020, "y": 5]), ("point_at", ["x": 300, "y": 4000]),
        ("click", ["x": "nan", "y": 5]), ("click", ["x": 1e300, "y": 5]), ("click", ["x": "inf", "y": 5]),
    ] as [(String, [String: Any])] {
        let step = HoloTools.translate(name: name, args: args)
        check(
            step.error?.hasSuffix("is not on it.") == true && step.lines.isEmpty && step.risky == nil && step.caption == nil,
            "\(name) \(args) is refused: \(step.error ?? String(describing: step.lines))")
    }
    let edge = HoloTools.translate(name: "drag_and_drop", args: ["x1": -10, "y1": 1010, "x2": 1000.4, "y2": -0.4])
    check(edge.lines == ["drag 0,1000 1000,0"], "up to 10 beyond an edge is rounding: \(edge.lines) \(edge.error ?? "")")
    check(HoloTools.translate(name: "scroll", args: ["direction": "down"]).lines == ["move 500,500", "scroll 500"], "a scroll needs no point")

    // As the client gives a call out, and as it is then translated.
    func step(_ name: String, _ arguments: String, _ picture: (width: Int, height: Int)?) -> HoloTools.Step {
        let placed = ClickScale.pixels.onGrid(arguments, tool: name, picture: picture) ?? arguments
        let args = (try? JSONSerialization.jsonObject(with: Data(placed.utf8))) as? [String: Any] ?? [:]
        return HoloTools.translate(name: name, args: args)
    }
    check(step("click", #"{"element":"Send","x":560,"y":350}"#, (1120, 700)).lines == ["click 500,500"], "pixels click where they meant")
    check(step("click", #"{"element":"Send","x":1320,"y":350}"#, (1120, 700)).error != nil, "pixels off the picture are refused")
    let blind = step("click", #"{"element":"Send","x":560,"y":350}"#, nil)
    check(blind.lines.isEmpty && blind.error?.contains("needs integer x and y") == true, "without the picture's size: \(blind.error ?? "")")
    let typed = step("write", #"{"text":"hi","x":5,"y":6,"submit":true}"#, nil)
    check(typed.lines.isEmpty && typed.error != nil, "nothing is typed without its click: \(typed.lines)")
}
