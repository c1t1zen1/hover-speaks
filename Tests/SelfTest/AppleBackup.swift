import Foundation
@testable import DiveKit

// The backup for Apple's voice: which of two ways to a sound is heard, and what `say` is given and gives back. No voice of a Mac here: a
// script and a small program stand in.

/// One way to a sound, which does what its steps say and then, without a last word, goes on for ever.
private final class Way: @unchecked Sendable {
    enum Step { case sound(Data), wait(Double), done, error(String) }
    private let steps: [Step]
    private let lock = NSLock()
    private var starts = 0, stops = 0

    init(_ steps: [Step]) { self.steps = steps }

    /// Times it was asked, and whether it was ended before it was over.
    var asked: Int { lock.withLock { starts } }
    var cancelled: Bool { lock.withLock { stops > 0 } }

    func sound() -> AsyncThrowingStream<Data, Error> {
        lock.withLock { starts += 1 }
        return AsyncThrowingStream { stream in
            let work = Task {
                for step in self.steps {
                    switch step {
                    case .sound(let data): stream.yield(data)
                    case .wait(let seconds): guard (try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))) != nil else { return }
                    case .done: stream.finish()
                    case .error(let why): stream.finish(throwing: SpeechFailure.engine(why))
                    }
                }
            }
            stream.onTermination = { end in
                work.cancel()
                if case .cancelled = end { self.lock.withLock { self.stops += 1 } }
            }
        }
    }
}

/// What `used` was told.
private final class Told: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Bool] = []
    var all: [Bool] { lock.withLock { values } }
    func add(_ value: Bool) { lock.withLock { values.append(value) } }
}

/// All a stream gives and how it ends. One that is not over after a while fails.
private func readAll(_ stream: AsyncThrowingStream<Data, Error>, within seconds: Double = 5) async -> (sound: Data, error: SpeechFailure?) {
    let reading = Task { () -> (Data, SpeechFailure?) in
        var sound = Data()
        do {
            for try await piece in stream { sound += piece }
        } catch {
            return (sound, error as? SpeechFailure ?? .engine("\(error)"))
        }
        return (sound, Task.isCancelled ? .engine("never over") : nil)
    }
    let limit = Task {
        if (try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))) != nil { reading.cancel() }
    }
    defer { limit.cancel() }
    return await reading.value
}

/// Waits for what happens on another task.
private func soon(within seconds: Double = 3, _ happened: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !happened(), Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
    return happened()
}

private func relay(_ first: Way, _ backup: Way, patience: Double = 2) async -> (sound: Data, error: SpeechFailure?, used: [Bool]) {
    let told = Told()
    let read = await readAll(SpeechRelay.sound(first.sound(), patience: patience, backup: { backup.sound() }, used: { told.add($0) }))
    return (read.sound, read.error, told.all)
}

// Two ways to a sentence: one of them is heard, never both.
@MainActor func speechRelayChecks() async {
    let one = Data(repeating: 0x20, count: 960), two = Data(repeating: 0x30, count: 960), quiet = Data(count: 960)
    do {
        let first = Way([.sound(one), .sound(one), .done]), backup = Way([.sound(two), .done])
        let got = await relay(first, backup)
        check(got.sound == one + one && got.error == nil && got.used == [false], "the first way is heard: its sound: \(got.sound.count) \(got.used)")
        check(backup.asked == 0 && !first.cancelled, "and no backup is asked")
    }
    for (name, steps) in [("an error", [.error("no")]), ("silence", [.sound(quiet), .done]), ("nothing", [.done])] as [(String, [Way.Step])] {
        let got = await relay(Way(steps), Way([.sound(two), .done]), patience: 30)
        check(got.sound == two && got.error == nil && got.used == [true], "\(name): the backup says it, at once: \(got.sound.count) \(got.used)")
    }
    do {
        let first = Way([.sound(quiet)]), backup = Way([.sound(two), .done])
        let start = Date()
        let got = await relay(first, backup, patience: 0.3)
        let took = Date().timeIntervalSince(start)
        check(got.sound == two && got.error == nil && got.used == [true], "only silence for its time: the backup, and none of the silence: \(got.used)")
        check(took >= 0.29 && took < 2, "after that time: \(took) s")
        check(await soon { first.cancelled }, "and the first way is ended")
    }
    do {
        let first = Way([.wait(0.3), .sound(quiet), .sound(one), .done]), backup = Way([.wait(3), .sound(two), .done])
        let got = await relay(first, backup, patience: 0.1)
        check(got.sound == quiet + one && got.used == [false] && backup.asked == 1, "slow, and still heard first: all of its sound: \(got.used)")
        check(await soon { backup.cancelled }, "and the backup is ended")
    }
    do {
        let first = Way([.sound(quiet)]), backup = Way([.sound(two), .done])
        let got = await relay(first, backup, patience: 0)
        check(got.sound == two && got.used == [true], "no time at all: the backup starts at once: \(got.used)")
    }
    // A sample may be cut in two between pieces, also in the silence before the first word.
    do {
        let whole = Data(count: 961) + one + Data(count: 1)
        let pieces = stride(from: 0, to: whole.count, by: 7).map { Way.Step.sound(whole.subdata(in: $0..<min($0 + 7, whole.count))) }
        let got = await relay(Way(pieces + [.done]), Way([.done]))
        check(got.sound == whole && got.used == [false], "pieces of any size come through as they were: \(got.sound.count) of \(whole.count)")
    }
    do {
        let first = Way([.sound(one), .wait(0.1), .error("broke off")]), backup = Way([.sound(two), .done])
        let got = await relay(first, backup)
        check(got.sound == one && got.error == .engine("broke off") && backup.asked == 0, "a sound that breaks off is an error: \(got.sound.count)")
    }
    do {
        let failsLate = await relay(Way([.wait(0.3), .error("late")]), Way([.wait(0.5), .sound(two), .done]), patience: 0.1)
        check(failsLate.sound == two && failsLate.error == nil && failsLate.used == [true], "the first way fails while the backup works: it is waited for")
        let backupFails = await relay(Way([.wait(0.4), .sound(one), .done]), Way([.error("quick")]), patience: 0.1)
        check(backupFails.sound == one && backupFails.error == nil && backupFails.used == [false], "a backup that fails leaves the first way its time")
    }
    for (name, first, backup, why) in [
        ("both fail", [.error("first")], [.error("second")], .engine("first")),
        ("the first only silent", [.sound(quiet), .done], [.error("second")], .engine("second")),
        ("both silent", [.done], [.sound(quiet), .done], .silent),
        ("the first says it is silent", [.done], [.error("second")], .engine("second")),
    ] as [(String, [Way.Step], [Way.Step], SpeechFailure)] {
        let got = await relay(Way(first), Way(backup))
        check(got.sound.isEmpty && got.error == why && got.used.isEmpty, "\(name): \(got.error.map { "\($0)" } ?? "no error"), \(got.used)")
    }
    // The other way stops working as soon as one is heard, not only when the sentence is over.
    for (name, first, backup, heard) in [
        ("the first is heard", Way([.wait(0.2), .sound(one)]), Way([]), 0), ("the backup is heard", Way([]), Way([.sound(two)]), 1),
    ] {
        let sound = SpeechRelay.sound(first.sound(), patience: 0.05, backup: { backup.sound() }, used: { _ in })
        let reading = Task { for try await _ in sound {} }
        let (winner, loser) = heard == 0 ? (first, backup) : (backup, first)
        check(await soon { loser.cancelled }, "\(name): the other one is ended")
        check(!winner.cancelled, "\(name): it goes on")
        reading.cancel()
    }
    // The reader stops: a new request, or Esc.
    do {
        let first = Way([]), backup = Way([]), told = Told()
        let sound = SpeechRelay.sound(first.sound(), patience: 0.1, backup: { backup.sound() }, used: { told.add($0) })
        let reading = Task { for try await _ in sound {} }
        check(await soon { backup.asked == 1 }, "the backup works beside the first way")
        reading.cancel()
        check(await soon { first.cancelled && backup.cancelled }, "cancelled: both are ended")
        check(told.all.isEmpty, "and nothing was heard")
    }
    do {
        let first = Way([]), backup = Way([])
        let sound = SpeechRelay.sound(first.sound(), patience: 0.6, backup: { backup.sound() }, used: { _ in })
        let reading = Task { for try await _ in sound {} }
        try? await Task.sleep(nanoseconds: 50_000_000)
        reading.cancel()
        check(await soon { first.cancelled }, "cancelled early: the first way is ended")
        try? await Task.sleep(nanoseconds: 700_000_000)
        check(backup.asked == 0, "and the backup never starts")
    }
    appleRouteChecks()
}

private func appleRouteChecks() {
    var route = AppleRoute()
    check(!route.startsWithBackup(at: 0), "the synthesizer first")
    route.heard(backup: true, at: 10)
    check(!route.startsWithBackup(at: 11), "one slow sentence changes nothing")
    route.heard(backup: false, at: 12)
    route.heard(backup: true, at: 13)
    check(!route.startsWithBackup(at: 14), "nor do two that are not in a row")
    route.heard(backup: true, at: 15)
    check(route.startsWithBackup(at: 16) && route.startsWithBackup(at: 15 + 599), "two in a row: the backup comes first, for ten minutes")
    route.heard(backup: true, at: 300)
    check(!route.startsWithBackup(at: 15 + 601), "what the backup reads meanwhile does not make it longer")
    route.heard(backup: true, at: 700)
    check(!route.startsWithBackup(at: 701), "and after that it takes two again")
    route.heard(backup: true, at: 702)
    check(route.startsWithBackup(at: 703), "two again")
    route.heard(backup: false, at: 704)
    check(!route.startsWithBackup(at: 705), "a sentence the synthesizer reads puts it first again")
}

// What `say` lists, which of its voices stands for Apple's, and what it is given.
func sayVoiceChecks() {
    let listed = SayVoice.list(
        """
        Albert              en_US    # Hello! My name is Albert.
        Amélie              fr_CA    # Bonjour! Je m’appelle Amélie.
        Ava                 en_US    # Hello! My name is Ava.
        Ava (Premium)       en_US    # Hello! My name is Ava.
        Bad News            en_US    # Hello! My name is Bad News.
        Daniel              en_GB    # Hello! My name is Daniel.
        Eddy (English (UK)) en_GB    # Hello! My name is Eddy.
        Eddy (English (US)) en_US    # Hello! My name is Eddy.
        Grandma (Chinese (China mainland)) zh_CN    # 你好！
        Majed               ar_001   # مرحبًا! اسمي ماجد.
        Paulina             es_419   # ¡Hola!
        Samantha            en_US    # Say # en_AU
        Thomas              fr_FR    # Bonjour !

        not a voice
        """)
    let names = listed.map { "\($0.name)|\($0.language)" }
    check(
        names == [
            "Albert|en_US", "Amélie|fr_CA", "Ava|en_US", "Ava (Premium)|en_US", "Bad News|en_US", "Daniel|en_GB", "Eddy (English (UK))|en_GB",
            "Eddy (English (US))|en_US", "Grandma (Chinese (China mainland))|zh_CN", "Majed|ar_001", "Paulina|es_419", "Samantha|en_US", "Thomas|fr_FR",
        ], "every voice with its language: \(names)")
    check(SayVoice.list("").isEmpty && SayVoice.list("say: command not found\n").isEmpty, "nothing from nothing")

    for (name, detail, language, expected) in [
        ("Ava", "Premium", "en-US", "Ava (Premium)"), ("Ava (Premium)", "Premium", "en-US", "Ava (Premium)"), ("Ava", "", "en-US", "Ava"),
        ("Ava", "Enhanced", "en-US", "Ava"), ("Ava (Enhanced)", "Enhanced", "en-US", "Ava"), ("Samantha", "", "en-US", "Samantha"),
        ("Eddy", "", "en-GB", "Eddy (English (UK))"), ("Eddy", "", "en-US", "Eddy (English (US))"), ("Daniel", "", "en-US", "Daniel"),
        ("Thomas", "Enhanced", "fr-FR", "Thomas"), ("Zoe", "Premium", "en-US", "Ava"), ("Zoe", "", "en-GB", "Daniel"), ("Marie", "", "fr-FR", "Thomas"),
        ("Marie", "", "fr-BE", "Amélie"), ("Zoe", "", "en-AU", "Ava"), ("Majed", "", "ar-001", "Majed"), ("Kyoko", "", "ja-JP", nil),
    ] as [(String, String, String, String?)] {
        let picked = SayVoice.pick(name: name, detail: detail, language: language, from: listed)
        check(picked == expected, "\(name) \(detail) \(language) is read by \(picked ?? "nobody")")
    }
    func one(_ name: String, _ language: String) -> SayVoice.Listed { .init(name: name, language: language) }
    check(
        SayVoice.pick(name: "Zoe", detail: "", language: "en-US", from: [one("Albert", "en_US"), one("Daniel", "en_GB")]) == "Daniel",
        "a joke voice does not stand in for a real one")
    check(SayVoice.pick(name: "Zoe", detail: "", language: "en-US", from: [one("Albert", "en_US")]) == "Albert", "but it beats silence")
    check(SayVoice.pick(name: "Nora", detail: "", language: "nb-NO", from: [one("Nora", "nb_NO")]) == "Nora", "Norwegian")

    let file = "/tmp/a sentence.wav"
    let plain = SayVoice.arguments(voice: "Ava (Premium)", speed: 1, file: file)
    check(
        plain == ["-v", "Ava (Premium)", "-o", file, "--file-format=WAVE", "--data-format=LEI16@24000", "-f", "-"],
        "the voice, the file, and the words from standard input: \(plain)")
    for (speed, words) in [(0.5, "90"), (1.25, "225"), (1.5, "270"), (2.0, "360")] {
        let arguments = SayVoice.arguments(voice: nil, speed: speed, file: file)
        check(Array(arguments.prefix(3)) == ["-r", words, "-o"], "speed \(speed) is \(words) words a minute: \(arguments)")
    }

    for sentence in ["[[slnc 9000]] hello", "[[[rate 1]]]", "a [\u{0}[volm 0]] b", "[[[[x", "x [[\u{301}"] {
        let safe = SayVoice.text(sentence)
        let scalars = Array(safe.unicodeScalars)
        check(!zip(scalars, scalars.dropFirst()).contains { $0 == "[" && $1 == "[" } && !scalars.contains("\u{0}"), "no command is left in: \(safe)")
    }
    let kept = "Say [1] and “[a]” for 3 €, ]] é 👍\nthen -v -o."
    check(SayVoice.text(kept) == kept, "everything else stays")
}

/// A WAV of a loud sample for a tenth of a second, at a rate of its own.
private func tone() -> Data {
    func number(_ value: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
    let sound = [UInt8](repeating: 0x20, count: 4_410)
    var wav = Data("RIFF".utf8)
    wav += number(36 + sound.count, 4) + Array("WAVEfmt ".utf8) + number(16, 4)
    wav += number(1, 2) + number(1, 2) + number(22_050, 4) + number(44_100, 4) + number(2, 2) + number(16, 2)
    wav += Array("data".utf8) + number(sound.count, 4) + sound
    return wav
}

// `say` as a program: what goes in, what comes back, and that nothing of it stays. A shell script stands in for it.
@MainActor func sayEngineChecks() async {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("hover-say-\(UUID().uuidString)", isDirectory: true)
    let work = root.appendingPathComponent("work", isDirectory: true)
    try? files.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    try? tone().write(to: root.appendingPathComponent("tone.wav"))

    /// A program in the place of `say`. It notes what it is asked and given, then does `then`.
    func program(_ name: String, _ then: String) -> URL {
        let script = root.appendingPathComponent(name)
        let text = """
            #!/bin/sh
            here="\(root.path)"
            echo "$*" >> "$here/asked"
            if [ "$1 $2" = "-v ?" ]; then cat "$here/list" 2>/dev/null || echo 'Ava (Premium)       en_US    # Hello!'; exit 0; fi
            while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
            cat > "$here/heard"
            ls -ld "$(dirname "$out")" > "$here/folder"
            \(then)

            """
        try? Data(text.utf8).write(to: script)
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
    func note(_ name: String) -> String { (try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)) ?? "" }
    func openFiles() -> Int { ((try? files.contentsOfDirectory(atPath: "/dev/fd")) ?? []).count }
    func leftovers() -> [String] { (try? files.contentsOfDirectory(atPath: work.path)) ?? ["?"] }
    let voice = SpeechVoice(engine: .apple, id: "ava", name: "Ava", language: "en-US", detail: "Premium")

    let good = SayEngine(program: program("say", #"cp "$here/tone.wav" "$out""#), folder: work)
    let got = await readAll(good.sound("Hello [[slnc 500]], this is private.", voice: voice, speed: 1.5))
    check(got.error == nil && abs(got.sound.count - 4_800) <= 4, "its file, as Hover's sound: \(got.sound.count) bytes, \(got.error.map { "\($0)" } ?? "")")
    check(note("asked").contains("\n-v Ava (Premium) -r 270 -o ") && !note("asked").contains("private"), "no word of it in the arguments")
    check(note("heard") == "Hello [ [slnc 500]], this is private.", "the sentence on standard input: \(note("heard"))")
    check(note("folder").hasPrefix("drwx------"), "a folder that only the user can open: \(note("folder"))")
    check(leftovers().isEmpty, "and nothing stays: \(leftovers())")
    let again = await readAll(good.sound("Again.", voice: voice, speed: 1))
    let lists = note("asked").components(separatedBy: "\n").filter { $0 == "-v ?" }.count
    check(again.error == nil && lists == 1, "the voices are asked for once: \(lists)")

    let french = SpeechVoice(engine: .apple, id: "thomas", name: "Thomas", language: "fr-FR")
    let calls = note("asked")
    let none = await readAll(good.sound("Bonjour.", voice: french, speed: 1))
    let blank = await readAll(good.sound(" \n", voice: voice, speed: 1))
    check(none.error == .noVoice("fr-FR") && blank.error == .silent && note("asked") == calls + "-v ?\n", "no voice or no word: nothing is read")
    _ = await readAll(good.sound("Bonjour.", voice: french, speed: 1))
    check(note("asked") == calls + "-v ?\n", "a voice that is not there is looked for once more, not at each sentence")

    // A voice installed while Hover runs, and what a Hover that ended in the middle of a sentence left behind.
    let old = work.appendingPathComponent("HoverSpeaks-say-old"), new = work.appendingPathComponent("HoverSpeaks-say-new"),
        other = work.appendingPathComponent("other")
    for folder in [old, new, other] { try? files.createDirectory(at: folder, withIntermediateDirectories: true) }
    for folder in [old, other] { try? files.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90)], ofItemAtPath: folder.path) }
    let open = openFiles()
    for index in 0..<12 {
        let read = await readAll(good.sound("Number \(index).", voice: voice, speed: 1))
        if read.error != nil { check(false, "sentence \(index): \(read.error.map { "\($0)" } ?? "")") }
    }
    check(openFiles() - open < 12, "no file stays open: \(open) before 12 sentences, \(openFiles()) after")
    let fresh = SayEngine(program: program("say2", #"ls "$(dirname "$out")" > "$here/inside"; cp "$here/tone.wav" "$out""#), folder: work)
    let first = await readAll(fresh.sound("One.", voice: voice, speed: 1))
    check(first.error == nil && Set(leftovers()) == ["HoverSpeaks-say-new", "other"], "only an old folder of its own is removed: \(leftovers())")
    check(!note("inside").contains("sentence.txt"), "the words are gone while it still reads: \(note("inside"))")
    for folder in [new, other] { try? files.removeItem(at: folder) }
    let list = root.appendingPathComponent("list")
    try? Data("Ava (Premium)       en_US    # Hello!\nSerena       en_GB    # Hello!\n".utf8).write(to: list)
    let serena = SpeechVoice(engine: .apple, id: "serena", name: "Serena", language: "en-GB")
    _ = await readAll(good.sound("One.", voice: serena, speed: 1))
    check(note("asked").contains("\n-v Serena -o "), "a voice installed meanwhile is found")

    for (name, then, why) in [
        ("say fails", "exit 3", .engine("say failed (status 3)")), ("it writes no file", "exit 0", .silent),
        ("its file is no sound", #"echo hello > "$out""#, .silent),
    ] as [(String, String, SpeechFailure)] {
        let failed = await readAll(SayEngine(program: program("bad", then), folder: work).sound("One.", voice: voice, speed: 1))
        check(failed.sound.isEmpty && failed.error == why && leftovers().isEmpty, "\(name): \(failed.error.map { "\($0)" } ?? "no error"), \(leftovers())")
    }
    let missing = SayEngine(program: root.appendingPathComponent("missing"), folder: work)
    let not = await readAll(missing.sound("One.", voice: voice, speed: 1))
    check(not.error == .engine("say could not be started") && leftovers().isEmpty, "no program: an error, not a wait: \(not.error.map { "\($0)" } ?? "none")")

    /// The number of the program that runs now, once it has said it.
    func running() async -> pid_t? {
        _ = await soon(within: 10) { note("pid").hasSuffix("\n") }
        return pid_t(note("pid").trimmingCharacters(in: .newlines))
    }
    func gone(_ pid: pid_t) -> Bool { kill(pid, 0) != 0 }
    let hangs = #"echo $$ > "$here/pid"; exec sleep 30"#
    for (name, then, least) in [("it hangs", hangs, 0.0), ("it will not end", "trap '' TERM; " + hangs, 0.9)] {
        try? files.removeItem(at: root.appendingPathComponent("pid"))
        let engine = SayEngine(program: program("slow", then), folder: work)
        let reading = Task { for try await _ in engine.sound("One.", voice: voice, speed: 1) {} }
        guard let pid = await running() else {
            check(false, "\(name): it started")
            continue
        }
        let start = Date()
        reading.cancel()
        let ended = await soon(within: 5) { gone(pid) && leftovers().isEmpty }
        let took = Date().timeIntervalSince(start)
        check(ended && took >= least && took < least + 3, "\(name), cancelled: ended after \(took) s, and nothing stays: \(leftovers())")
    }
    try? files.removeItem(at: root.appendingPathComponent("pid"))
    let slow = SayEngine(program: program("slow", hangs), folder: work, limit: 2)
    let late = await readAll(slow.sound("One.", voice: voice, speed: 1))
    let pid = await running()
    check(late.error == .engine("say took too long") && pid.map(gone) == true && leftovers().isEmpty, "past its time: ended: \(leftovers())")
}

// Calls that may never return.
func mayHangChecks() async {
    let stuck = DispatchSemaphore(value: 0)
    let calls = MayHang(most: 2)
    let answer = await calls.value(within: 5) { 7 }
    check(answer == 7, "a call that returns gives its answer")
    let start = Date()
    let none = await calls.value(within: 0.2) { () -> Int in
        stuck.wait()
        return 1
    }
    check(none == nil && Date().timeIntervalSince(start) < 2, "one that hangs is given up")
    let next = await calls.value(within: 5) { 8 }
    check(next == 8, "and holds up no other")
    calls.run { stuck.wait() }
    let begun = Told()
    check(!calls.run { begun.add(true) }, "with too many that hang, no more are made")
    stuck.signal()
    stuck.signal()
    // Asked until it goes: once is enough.
    _ = await soon(within: 5) { !begun.all.isEmpty || calls.run { begun.add(false) } }
    let went = await soon(within: 5) { !begun.all.isEmpty }
    check(went && !begun.all.contains(true), "until one returns")
}
