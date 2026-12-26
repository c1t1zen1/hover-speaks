import Foundation
@testable import DiveKit

/// What a task cost: the right price for the right server, never a guess, and "at least" when a call said nothing.
func taskCostChecks() {
    let h = URL(string: "https://api.hcompany.ai/v1/chat/completions")!
    let mine = URL(string: "http://127.0.0.1:8080/v1/chat/completions")!
    let other = URL(string: "https://llm.example.com/v1/chat/completions")!
    let used = TaskCost.Tokens(prompt: 10_000, cached: 8_000, completion: 500)

    var cost = TaskCost()
    cost.add(model: "holo4-27b", server: h, tokens: used)
    check(abs(cost.dollars - 0.00262) < 1e-9, "fresh, cached and written tokens each at their price: \(cost.dollars)")
    check(cost.line(seconds: 13.6, steps: 6, french: false) == "14 s · 6 steps · $0.003", "the line: \(cost.line(seconds: 13.6, steps: 6, french: false))")
    check(cost.line(seconds: 0.2, steps: 1, french: true) == "1 s · 1 étape · 0,003 $", "in French: \(cost.line(seconds: 0.2, steps: 1, french: true))")
    cost.add(model: "holo4-27b", server: h, tokens: nil)
    check(cost.amount(french: false) == "at least $0.003" && cost.unreported == 1 && cost.calls == 2, "a call without usage: at least")
    check(cost.amount(french: true) == "au moins 0,003 $", "at least, in French")

    var hover = TaskCost()
    hover.add(model: "holo4-27b-hover", server: h, tokens: used)
    check(hover.amount(french: false) == "11k tokens", "no published price, so tokens: \(hover.amount(french: false) ?? "nil")")
    check(hover.amount(french: true) == "11k jetons", "tokens in French")
    hover.add(model: "holo4-35b-a3b", server: h, tokens: TaskCost.Tokens(prompt: 1000, completion: 1000))
    check(hover.amount(french: false) == "$0.002 + 11k tokens", "priced and unpriced calls: \(hover.amount(french: false) ?? "nil")")

    var local = TaskCost()
    local.add(model: "holo4-27b", server: mine, tokens: used)
    local.add(model: "holo4-27b", server: mine, tokens: nil)
    check(local.amount(french: false) == "free on your server" && local.unreported == 0, "this Mac is free, usage or not")
    check(local.amount(french: true) == "gratuit sur votre serveur", "free, in French")

    var far = TaskCost()
    far.add(model: "holo4-27b", server: other, tokens: used)
    check(far.amount(french: false) == "11k tokens", "H's price is not another company's")
    var silent = TaskCost()
    silent.add(model: "m", server: other, tokens: nil)
    check(silent.amount(french: false) == "cost unknown", "nothing reported: no figure")
    check(TaskCost().amount(french: false) == nil && TaskCost().line(seconds: 3, steps: 0, french: false) == "3 s", "no call, no amount")

    for host in ["localhost", "mybox.local", "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.1.4", "169.254.1.1", "[::1]", "[fd00::1]"] {
        check(ServerAddress.isNear(URL(string: "http://\(host):8000/v1")!), "\(host) is private")
    }
    for host in ["8.8.8.8", "172.32.0.1", "192.169.0.1", "example.com", "10.example.com", "fd-models.example.com"] {
        check(!ServerAddress.isNear(URL(string: "https://\(host)/v1")!), "\(host) is not private")
    }

    let prices: [String: Any] = ["m": "1,0.1,2", "n": [1, 2], "bad": "a,b", "holo4-27b": "0,0,0"]
    check(TaskCost.billing(model: "m", server: other, prices: prices) == .priced(.init(input: 1, cached: 0.1, output: 2)), "a price set as text")
    check(TaskCost.billing(model: "n", server: other, prices: prices) == .priced(.init(input: 1, cached: 1, output: 2)), "without a cached price")
    check(TaskCost.billing(model: "bad", server: other, prices: prices) == .unknown, "a price that cannot be read is no price")
    check(TaskCost.billing(model: "holo4-27b", server: h, prices: prices) == .priced(.init(input: 0, cached: 0, output: 0)), "the user's price wins")

    check(
        TaskCost.Tokens(usage: ["prompt_tokens": 5, "completion_tokens": 1, "prompt_tokens_details": ["cached_tokens": 3]])
            == .init(prompt: 5, cached: 3, completion: 1), "usage read")
    check(TaskCost.Tokens(usage: nil) == nil, "no usage, no tokens")

    let meter = CallMeter()
    let before = meter.begin(model: "holo4-27b", server: h, at: 1)
    let dropped = meter.begin(model: "holo4-27b", server: h, at: 11)
    let done = meter.begin(model: "holo4-27b", server: h, at: 12)
    let open = meter.begin(model: "holo4-27b", server: h, at: 13)
    let later = meter.begin(model: "holo4-27b", server: h, at: 30)
    meter.end(before, tokens: used); meter.end(done, tokens: used); meter.drop(dropped)
    check(meter.pending(since: 10, until: 20), "one is still under way")
    let taken = meter.take(since: 10, until: 20)
    check(taken.calls == 2 && taken.unreported == 1, "the task's own calls, the open one unreported; not the older or later ones")
    meter.end(open, tokens: used); meter.end(later, tokens: used)
    check(meter.take(since: 0, until: 40).calls == 1, "a later task's call stays for it")
}
