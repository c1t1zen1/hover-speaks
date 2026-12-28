import Foundation
@testable import DiveKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if canImport(ImageIO)
    import CoreGraphics
    import ImageIO
#endif

/// The user's own server: which addresses may be used, when H may stand in, whose key goes where and how an answer is read.
func serverRulesChecks() async {
    for near in [
        "http://127.0.0.1:8080/v1", "http://localhost/v1", "http://[::1]:8000/v1", "http://10.0.0.4/v1", "http://192.168.1.20:8000/v1",
        "http://172.16.0.1/v1", "http://172.31.255.1/v1", "http://169.254.1.1/v1", "http://100.101.1.2/v1", "http://jetson:8080/v1",
        "http://studio.local:1234/v1", "http://box.lan/v1", "http://[fd12:3456::1]/v1", "http://[fe80::1]/v1",
    ] {
        check(ServerAddress.problem(URL(string: near)!) == nil, "http is fine near: \(near)")
    }
    for far in [
        "http://api.example.com/v1", "http://8.8.8.8/v1", "http://172.32.0.1/v1", "http://192.169.0.1/v1", "http://134744072/v1",
        "http://0x08080808/v1", "http://10.example.com/v1", "http://127.0.0.1.example.com/v1", "http://[2001:4860::1]/v1", "http://010.0.0.1/v1",
    ] {
        check(ServerAddress.problem(URL(string: far)!) == .insecure, "http is refused: \(far)")
        check(ServerAddress.problem(URL(string: far.replacingOccurrences(of: "http:", with: "https:"))!) == nil, "https is fine: \(far)")
    }
    check(
        ["localhost:8080/v1", "ftp://host/v1", "http://", "https://user:pw@example.com/v1"].allSatisfy { ServerAddress.parse($0) == nil },
        "not addresses")
    check(ServerAddress.parse(" http://127.0.0.1:8080/v1/ \n")?.absoluteString == "http://127.0.0.1:8080/v1", "spaces and a closing slash go")
    check(ServerAddress.problem(ServerAddress.invalid) == .badAddress, "an address that cannot be read sends nothing")

    let local = URL(string: "http://127.0.0.1:8080/v1")!
    check(
        ServerProblem.silent.sentence(local) == "Your model server at 127.0.0.1:8080 did not answer.",
        "the sentence names the server: \(ServerProblem.silent.sentence(local))")
    check(
        ServerProblem.of(status: 401, message: "") == .refusedKey && ServerProblem.of(status: 503, message: "") == .serverError(503)
            && ServerProblem.of(status: 404, message: "") == .missing, "each status has its sentence")

    var server = ModelServer(base: local)
    check(!server.mayUseH(hasHKey: true, status: nil) && !server.mayUseH(hasHKey: true, status: 503), "H never stands in unless allowed")
    server.fallbackToH = true
    check(server.mayUseH(hasHKey: true, status: nil) && server.mayUseH(hasHKey: true, status: 503), "allowed, H stands in")
    check(!server.mayUseH(hasHKey: false, status: nil), "not without an H key")
    check(!server.mayUseH(hasHKey: true, status: 401) && !server.mayUseH(hasHKey: true, status: 400), "not for a refusal")
    check(!ModelServer(fallbackToH: true).mayUseH(hasHKey: true, status: nil), "nothing to stand in for on H")
    check(ModelServer().limit(2) == 2 && ModelServer().limit(2.5) == 2.5, "H's limits stay")
    check(ModelServer(base: local, timeout: 120).limit(2) == 30 && ModelServer(base: local, timeout: 8).limit(2) == 8, "an own server's checks get longer")
    check(server.timeout == 300 && server.limit(2) == 75, "and minutes to answer, when the user set nothing")

    check(ModelServer.saved(address: nil, source: nil, environment: "e") == "e", "the environment's server")
    check(ModelServer.saved(address: nil, source: "h", environment: "e") == nil, "H chosen on the Model page")
    check(ModelServer.saved(address: "a", source: "h", environment: "e") == "a", "an address written later counts")

    let other = URL(string: "https://api.example.com/v1")!
    let stored = OwnKeys.updated(nil, origin: ServerAddress.origin(local), key: " k1 ")
    func key(_ url: URL, _ environment: String?, _ environmentURL: URL?, _ configured: URL?) -> String? {
        OwnKeys.key(for: url, stored: stored, environment: environment, environmentURL: environmentURL, configured: configured)
    }
    check(key(local, nil, nil, local) == "k1", "the key of this server")
    check(key(other, nil, nil, other) == nil, "another server does not get it")
    check(key(URL(string: "http://127.0.0.1:9999/v1")!, nil, nil, nil) == nil, "nor another port")
    check(key(other, "env", nil, other) == "env", "HOLO_BASE_KEY with the server in the settings")
    check(key(other, "env", local, other) == nil, "a key written for the environment's server stays with it")
    check(OwnKeys.updated(stored, origin: ServerAddress.origin(local), key: "") == nil, "an empty key removes it")

    check(WordAnswer.yesNo(" Yes.\n") == true && WordAnswer.yesNo("**No**") == false && WordAnswer.yesNo("<think>\n</think>\nyes") == true, "a word")
    check(
        ["Yes, but to Paul", "Not sure", "", "yes no", "<think> yes", "Y"].allSatisfy { WordAnswer.yesNo($0) == nil },
        "anything more is no answer")
    check(WordAnswer.letter("b)", among: ["A", "B"]) == "B" && WordAnswer.letter("A or B", among: ["A", "B"]) == nil, "a letter")
    check(WordAnswer.content(Data(#"{"choices":[{"message":{"content":"No"}}]}"#.utf8)) == "No", "the word of a reply")

    var body: [String: Any] = ["max_tokens": 4, "chat_template_kwargs": [:] as [String: Any]]
    var facts = ServerFacts(["noTemplateKwargs": true, "maxCompletionTokens": true])
    facts.apply(to: &body)
    check(body["max_completion_tokens"] as? Int == 4 && body.count == 1, "what a server refuses is left out")
    facts.logprobs = false
    check(ServerFacts(facts.stored) == facts && ServerFacts().logprobs == nil, "facts are kept")
    for scale in [ClickScale.grid, .pixels, .unit] {
        facts.clicks = scale
        check(ServerFacts(facts.stored).clicks == scale, "so is the scale its model clicks in: \(scale)")
    }
    check(ServerFacts(["logprobs": true, "noTemplateKwargs": false]).clicks == .grid, "a server saved before is on the grid")

    await serverCheckChecks()
    await clickCheckChecks()
    #if canImport(ImageIO)
        clickPictureChecks()
    #endif
}

/// A chat reply that calls `name`.
private func calling(_ name: String, _ arguments: String) -> String {
    let call: [String: Any] = ["id": "1", "type": "function", "function": ["name": name, "arguments": arguments]]
    let reply: [String: Any] = ["choices": [["message": ["tool_calls": [call]]]]]
    return String(decoding: (try? JSONSerialization.data(withJSONObject: reply)) ?? Data(), as: UTF8.self)
}

private func clicking(_ x: Double, _ y: Double) -> String { calling("click", #"{"element":"square","x":\#(x),"y":\#(y)}"#) }

/// The colour a click request asks for; nil for any other request.
private func colourAsked(_ request: URLRequest) -> String? {
    let sent = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    return ["red", "blue"].first { sent.contains("Click the centre of the \($0) square.") }
}

/// The test behind the Model page, against a server that is only a function.
private func serverCheckChecks() async {
    let base = URL(string: "http://127.0.0.1:8080/v1")!
    let listed = #"{"data":[{"id":"m"}]}"#
    let called = #"{"choices":[{"message":{"tool_calls":[{"id":"1"}]}}]}"#
    func run(_ url: URL, model: String?, _ models: (Int, String), _ chat: (Int, String) = (200, "")) async -> ServerCheck.Result {
        await ServerCheck.report(base: url, key: "k", model: model, toolChoice: nil, timeout: 5) { request in
            let path = request.url!.path
            if let colour = colourAsked(request) { return (Data((colour == "red" ? clicking(875, 150) : clicking(175, 800)).utf8), 200) }
            if path.hasSuffix("/chat/completions") { return (Data(chat.1.utf8), chat.0) }
            if !path.hasPrefix("/v1") { return (Data(), 404) }
            return (Data(models.1.utf8), models.0)
        }.result
    }
    let ok = await run(base, model: "m", (200, listed), (200, called))
    check(ok == .ready(models: ["m"]), "a model that takes a picture and calls a tool: \(ok)")
    let list = await run(base, model: nil, (200, listed))
    check(list == .ready(models: ["m"]), "the list alone")
    let key = await run(base, model: "m", (401, ""))
    check(key == .refused, "a wrong key")
    let absent = await run(base, model: "x", (200, listed))
    check(absent == .noModel(models: ["m"]), "a model it does not serve")
    let short = await run(URL(string: "http://127.0.0.1:8080")!, model: "m", (200, listed))
    check(short == .needsV1(base), "an address without /v1: \(short)")
    let blind = await run(base, model: "m", (200, listed), (500, #"{"error":{"message":"image input is not supported - hint: provide the mmproj"}}"#))
    check(blind == .noImages, "llama.cpp without --mmproj")
    let handless = await run(base, model: "m", (200, listed), (500, #"{"error":{"message":"tools param requires --jinja flag"}}"#))
    check(handless == .noTools, "llama.cpp without --jinja")
    let silent = await run(base, model: "m", (200, listed), (200, #"{"choices":[{"message":{"content":"white"}}]}"#))
    check(silent == .noTools, "no tool call")
    let down = await ServerCheck.report(base: base, key: nil, model: "m", toolChoice: nil, timeout: 5) { _ in throw URLError(.cannotConnectToHost) }
    check(down.result == .unreachable, "nothing there")
    var asked = false
    let far = await ServerCheck.report(base: URL(string: "http://example.com/v1")!, key: "k", model: "m", toolChoice: nil, timeout: 5) { _ in
        asked = true
        return (Data(), 200)
    }
    check(!far.result.passed && !asked, "a public http address is not even asked")
    let picky = await ServerCheck.report(base: base, key: nil, model: "m", toolChoice: nil, timeout: 5) { request in
        if request.httpMethod != "POST" { return (Data(listed.utf8), 200) }
        let sent = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        if sent.contains("chat_template_kwargs") { return (Data("unknown argument chat_template_kwargs".utf8), 400) }
        if let colour = colourAsked(request) { return (Data((colour == "red" ? clicking(875, 150) : clicking(175, 800)).utf8), 200) }
        return (Data(called.utf8), 200)
    }
    check(picky.result.passed && picky.facts.noTemplateKwargs, "what it refuses is remembered")
}

/// Where the model clicks on the test picture, which decides how its points are read, or that it cannot be used.
private func clickCheckChecks() async {
    let base = URL(string: "http://127.0.0.1:8080/v1")!
    func report(model: String? = "m", _ red: (Int, String), _ blue: (Int, String)) async -> (ServerCheck.Report, [URLRequest]) {
        var sent: [URLRequest] = []
        let report = await ServerCheck.report(base: base, key: "k", model: model, toolChoice: nil, timeout: 90) { request in
            sent.append(request)
            if request.httpMethod != "POST" { return (Data(#"{"data":[{"id":"m"}]}"#.utf8), 200) }
            let answer = colourAsked(request).map { $0 == "red" ? red : blue } ?? (200, calling("report", "{}"))
            if answer.0 == 0 { throw URLError(.timedOut) }
            return (Data(answer.1.utf8), answer.0)
        }
        return (report, sent.filter { $0.httpMethod == "POST" })
    }
    for (red, blue, scale) in [
        (clicking(875, 150), clicking(175, 800), ClickScale.grid), (clicking(980, 105), clicking(196, 560), .pixels),
        (clicking(0.875, 0.15), clicking(0.175, 0.8), .unit),
        (calling("click", #"{"x":"980","y":"105"}"#), clicking(196, 560), .pixels),
    ] {
        let (found, sent) = await report((200, red), (200, blue))
        check(found.result == .ready(models: ["m"]) && found.facts.clicks == scale, "a model that clicks in \(scale): \(found.result)")
        check(sent.count == 3 && sent.map(colourAsked) == [nil, "red", "blue"], "the tool test, then each square")
    }
    let (_, sent) = await report((200, clicking(875, 150)), (200, clicking(175, 800)))
    let click = sent.dropFirst().first
    let body = (try? JSONSerialization.jsonObject(with: click?.httpBody ?? Data())) as? [String: Any] ?? [:]
    let tools = body["tools"] as? [[String: Any]] ?? []
    let real = HoloTools.schemas.filter { ($0["function"] as? [String: Any])?["name"] as? String == "click" }
    check(tools as NSArray == real as NSArray && real.count == 1, "Hover’s own click tool and no other")
    check(
        body["max_tokens"] as? Int == 1024 && body["temperature"] as? Int == 0 && body["model"] as? String == "m"
            && body["tool_choice"] as? String == "auto" && body["stream"] as? Bool == false, "asked like the tool test: \(body.keys.sorted())")
    check(click?.value(forHTTPHeaderField: "Authorization") == "Bearer k" && click?.timeoutInterval == 90, "with the key and the time")
    let content = (body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]] ?? []
    let url = (content.first?["image_url"] as? [String: Any])?["url"] as? String
    check(url == "data:image/png;base64," + ClickScale.testPicture, "and the test picture")

    let right = clicking(875, 150), other = clicking(175, 800)
    for (red, blue, why) in [
        (clicking(500, 500), other, "a click beside the square"), (right, clicking(500, 500), "the second one missed"),
        (other, right, "the squares swapped"), (right, clicking(196, 560), "two habits at once"),
        (#"{"choices":[{"message":{"content":"The red square is top right."}}]}"#, other, "an answer in words"),
        (calling("answer", #"{"content":"875,150"}"#), other, "another tool"), (calling("click", #"{"element":"red"}"#), other, "no point"),
        (right, "{}", "no message"), (right, #"{"error":{"message":"out of memory"}}"#, "an error with a 200"),
    ] {
        let (found, _) = await report((200, red), (200, blue))
        check(found.result == .missesTarget && !found.result.passed, "\(why) is no pass: \(found.result)")
    }
    let (failed, _) = await report((500, #"{"error":{"message":"out of memory"}}"#), (200, other))
    check(failed.result == .failed("Your model server at 127.0.0.1:8080 had an error (500)."), "a server error is named: \(failed.result)")
    let (late, _) = await report((200, right), (0, ""))
    check(late.result == .failed("Your model server at 127.0.0.1:8080 did not answer within 90 seconds."), "so is a slow one: \(late.result)")
    let (listed, none) = await report(model: nil, (200, right), (200, other))
    check(listed.result == .ready(models: ["m"]) && none.isEmpty, "finding the models sends no picture")
    check(
        ServerCheck.Result.missesTarget.sentence(base)
            == "This model did not click where it was asked on a test picture. Hover would click in the wrong place with it: pick another model.",
        "what the Model page says")

    var kwargs: [Bool] = []
    let picky = await ServerCheck.report(base: base, key: nil, model: "m", toolChoice: "required", timeout: 5) { request in
        if request.httpMethod != "POST" { return (Data(#"{"data":[{"id":"m"}]}"#.utf8), 200) }
        let sent = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        kwargs.append(sent.contains("chat_template_kwargs"))
        if sent.contains("chat_template_kwargs") { return (Data("unknown argument chat_template_kwargs".utf8), 400) }
        if sent.contains(#""max_tokens""#) { return (Data("use max_completion_tokens".utf8), 400) }
        if let colour = colourAsked(request) {
            check(sent.contains(#""max_completion_tokens":1024"#) && sent.contains(#""tool_choice":"required""#), "the same facts and choice")
            return (Data((colour == "red" ? clicking(980, 105) : clicking(196, 560)).utf8), 200)
        }
        return (Data(calling("report", "{}").utf8), 200)
    }
    check(picky.result.passed && picky.facts.clicks == .pixels && picky.facts.maxCompletionTokens, "what it refuses is left out: \(picky.result)")
    check(kwargs == [true, false, false, false, false], "and not sent again with the clicks: \(kwargs)")
}

#if canImport(ImageIO)
    /// The picture of the click test holds its squares where ClickScale says.
    private func clickPictureChecks() {
        let size = ClickScale.testSize
        var pixels = [UInt8](repeating: 0, count: size.width * size.height * 4)
        guard let data = Data(base64Encoded: ClickScale.testPicture), let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == size.width, image.height == size.height
        else { check(false, "the test picture reads, at its size"); return }
        pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: size.width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        }
        /// "red", "blue" or neither, at a pixel from the top left.
        func colour(_ x: Int, _ y: Int) -> String? {
            let at = (y * size.width + x) * 4, red = pixels[at], blue = pixels[at + 2]
            return red > 170 && blue < 100 ? "red" : blue > 170 && red < 100 ? "blue" : nil
        }
        let half = Int(ClickScale.squareWidth) / 2
        for target in ClickScale.targets {
            let x = Int(target.x), y = Int(target.y)
            let inside = [(x, y), (x - half + 1, y - half + 1), (x + half - 2, y + half - 2)].map { colour($0.0, $0.1) }
            let outside = [(x - half - 2, y), (x + half + 1, y), (x, y - half - 2), (x, y + half + 1)].map { colour($0.0, $0.1) }
            check(inside.allSatisfy { $0 == target.colour } && outside.allSatisfy { $0 == nil }, "the \(target.colour) square is at \(x),\(y)")
        }
    }
#endif
