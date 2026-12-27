@testable import DiveKit

/// Answers are shown formatted, also while they are being written.
func answerMarkdownChecks() {
    typealias Line = AnswerMarkdown.Line
    typealias Run = AnswerMarkdown.Run
    func plain(_ text: String, complete: Bool = true) -> [String] {
        AnswerMarkdown.lines(text, complete: complete).map { $0.runs.map(\.text).joined() }
    }
    let answer = "Here:\n\n**Apps & web**\n- Open *Slack*\n  - a channel\n2. Run `ls -a`\n\n## Next\nDone."
    check(
        AnswerMarkdown.lines(answer) == [
            Line(runs: [Run(text: "Here:")]),
            Line(runs: [Run(text: "Apps & web", bold: true)], gap: true),
            Line(runs: [Run(text: "Open "), Run(text: "Slack", italic: true)], marker: "•"),
            Line(runs: [Run(text: "a channel")], marker: "•", level: 1),
            Line(runs: [Run(text: "Run "), Run(text: "ls -a", code: true)], marker: "2."),
            Line(runs: [Run(text: "Next")], title: true, gap: true),
            Line(runs: [Run(text: "Done.")]),
        ], "titles, lists, bold, italic and code")
    for text in ["5 * 3 * 2 = 30", "snake_case_name", "2 ** 3", "a* note", "-5 degrees", "[1] is a source", "3.5 km", "**open"] {
        check(plain(text) == [text], "no mark in: \(text)")
    }
    check(plain("```sh\nls *.txt\n```") == ["ls *.txt"], "a code block keeps its signs")
    check(plain("See [the page](https://a.co/b).") == ["See the page (https://a.co/b)."], "a link keeps its address")
    check(plain(#"1 \* 2"#) == ["1 * 2"], "an escaped sign")
    tableChecks()
    check(AnswerMarkdown.lines("**Appl", complete: false) == [Line(runs: [Run(text: "Appl", bold: true)])], "bold before its end arrives")
    check(plain("Hi\n-", complete: false) == ["Hi"] && plain("Hi\n**", complete: false) == ["Hi"], "a half-received mark waits")
    check(plain("See [the pa", complete: false) == ["See "] && plain("See [the page](htt", complete: false) == ["See "], "so does a link")
    // Whatever the cut, the marks never flash on screen.
    let flashes = (1..<answer.count).contains { cut in
        plain(String(answer.prefix(cut)), complete: false).contains { $0.contains("*") || $0.contains("`") || $0.contains("#") }
    }
    check(!flashes, "no mark shows while the answer is written")
}

private func tableChecks() {
    typealias Run = AnswerMarkdown.Run
    func table(_ text: String) -> AnswerMarkdown.Table? { AnswerMarkdown.lines(text).first { $0.table != nil }?.table }
    func words(_ row: [[Run]]) -> [String] { row.map { $0.map(\.text).joined() } }
    let text = "Two flights:\n| Airline | Price |\n|:--|--:|\n| **Air France** | 120 € |\n| easyJet | 64 € |\n\nThe second is cheaper."
    let lines = AnswerMarkdown.lines(text)
    check(
        lines.count == 3
            && lines[1].table
                == AnswerMarkdown.Table(
                    header: [[Run(text: "Airline")], [Run(text: "Price")]],
                    rows: [[[Run(text: "Air France", bold: true)], [Run(text: "120 €")]], [[Run(text: "easyJet")], [Run(text: "64 €")]]],
                    sides: [.left, .right]),
        "a table between two sentences")
    check(
        lines[1].table?.list.map { ($0.marker ?? "") + words([$0.runs])[0] } == ["Air France", "•Price: 120 €", "easyJet", "•Price: 64 €"],
        "a table too wide reads as a list")
    check(table("a | b\n--- | :-:\n1 | 2")?.rows.map(words) == [["1", "2"]], "no sign at the ends of the lines")
    check(
        table("| a | b |\n|---|---|\n| 1 |\n| x \\| y | `p` | q |\n| c<br>d | |")?.rows.map(words) == [["1", ""], ["x | y", "p | q"], ["c\nd", ""]],
        "missing, escaped, extra and broken cells")
    check(table("| | |\n|---|---|\n| Total | 3 |")?.header == [], "columns without names")
    check(table("| a | b |\n|---|---|\n| 1 | 2 |\nDone.")?.rows.count == 1, "text right after a table")
    for text in ["ls | wc -l", "a | b\nc | d", "```\n| a |\n|---|\n```"] { check(table(text) == nil, "no table in: \(text)") }
    // It appears whole: no sign, and no column that moves.
    let end = text.distance(from: text.startIndex, to: text.range(of: "The second")!.lowerBound)
    let shown = (1...text.count).map { AnswerMarkdown.lines(String(text.prefix($0)), complete: false) }
    check(!shown.contains { $0.contains { $0.runs.contains { $0.text.contains("|") } } }, "no sign of a table shows while it is written")
    check(shown.enumerated().allSatisfy { i, lines in lines.contains { $0.table != nil } == (i + 1 >= end) }, "a table waits for its last row")
}
