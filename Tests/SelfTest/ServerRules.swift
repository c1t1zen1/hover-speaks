import Foundation
@testable import DiveKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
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
    check(server.limit(2) == 30 && ModelServer(base: local, timeout: 8).limit(2) == 8, "an own server's checks get longer")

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

    await serverCheckChecks()
}

/// The test behind the Model page, against a server that is only a function.
private func serverCheckChecks() async {
    let base = URL(string: "http://127.0.0.1:8080/v1")!
    let listed = #"{"data":[{"id":"m"}]}"#
    let called = #"{"choices":[{"message":{"tool_calls":[{"id":"1"}]}}]}"#
    func run(_ url: URL, model: String?, _ models: (Int, String), _ chat: (Int, String) = (200, "")) async -> ServerCheck.Result {
        await ServerCheck.report(base: url, key: "k", model: model, toolChoice: nil, timeout: 5) { request in
            let path = request.url!.path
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
        return (Data(called.utf8), 200)
    }
    check(picky.result.passed && picky.facts.noTemplateKwargs, "what it refuses is remembered")
}
