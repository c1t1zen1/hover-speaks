# Hover Speaks v1: three gaps

What v1 (`hover-speaks-v1.md`) leaves open, in the owner's order: a backup for Apple's voice, safer and surer clicks, and
a check of where another provider's model clicks. The rules of v1 that do not bend hold here too.

## Rules for every part

- Swift 5 mode, macOS 14 and later. No new dependency.
- Decisions go in Foundation-only files, tested on Linux and macOS. Sound, Accessibility and windows are tested on macOS.
- Every safety check stays. What sends, deletes, pays or closes keeps today's strict rule: one exact name, or no click.
- A sentence never leaves the Mac, is never a program's argument (`ps` shows those), and is never logged.
- `scripts/lint.sh` stays clean: strict swift-format, 160 columns.

## What could bite a user

1. The first sentence after launch is slow, not broken: a slow voice must not be marked as broken for good.
2. Esc while the backup is still making its sound: nothing may play afterwards, and no process or file may stay behind.
3. Two “Edit” buttons at about the same distance: no guess. The model is told where each one is.
4. A model that counts in pixels, while H answers a fallback in the 0–1000 grid: H's points must not be converted.
5. A model's own earlier calls in the history must keep the numbers it wrote.

## A. A backup for Apple's voice

`AVSpeechSynthesizer.write` can give no sound. Then `/usr/bin/say`, writing to a file, reads the same sentence with the
same Apple voice. Its sound goes through the same player, so the microphone rules, Esc and the echo guard do not change.

| File | What |
| --- | --- |
| `Speech/SpeechRelay.swift` (new, Foundation) | `enum SpeechRelay`: `static func sound(_ first: AsyncThrowingStream<Data, Error>, patience: TimeInterval, backup: @escaping @Sendable () -> AsyncThrowingStream<Data, Error>, used: @escaping @Sendable (Bool) -> Void) -> AsyncThrowingStream<Data, Error>`. The backup starts when `first` fails, ends without audible sound, or gives none for `patience` seconds. Whichever is heard first is used, the other is cancelled. `used(true)`: the backup spoke. Cancelling the reader cancels both. |
| same file | `struct AppleRoute`: `mutating func heard(backup: Bool, at: TimeInterval)`, `func startsWithBackup(at: TimeInterval) -> Bool`. After two sentences in a row that needed the backup it comes first, for ten minutes or until `write` is heard first. Then `write` is tried first again. |
| `Speech/SayVoice.swift` (new, Foundation) | `struct Listed { name, language }`, `static func list(_ output: String) -> [Listed]` (`say -v ?`), `static func pick(name:detail:language:from:) -> String?`, `static func arguments(voice: String?, speed: Double, file: String) -> [String]`, `static func text(_ sentence: String) -> String` (no `[[…]]` commands). |
| `Speech/SayEngine.swift` (new) | Runs `say`: text on its standard input, a WAV of 24 kHz PCM16 in a private folder that is removed at the end. Ended on cancel and after 15 s. |
| `Speech/MayHang.swift` (new, Foundation) | Calls to macOS that may never return, each on a queue of its own: a synthesizer that hangs holds up neither `say` nor the next sentence. |
| `Speech/AppleVoices.swift` | `sound` uses the relay (patience 1.5 s) and `AppleRoute`. |
| `Speech/VoiceReadiness.swift`, `Mouth.swift` | Apple's voice gets 6 s for its first sound, not 4: both ways have to fit. |
| `Sources/HoverBench/Voices.swift` (new) | `HoverBench --voices ["text"]`: for each way, the time to the first sound and the length. Nothing is played. |

Tests: `Tests/SelfTest/AppleBackup.swift`, `speechRelayChecks()`, `sayVoiceChecks()`, `appleBackupChecks()` (macOS: a real sentence, as data only).

## B. Clicks

| File | What |
| --- | --- |
| `Input/ControlChoice.swift` (new, Foundation) | `ControlChoice.pick(_ frames: [CGRect], at: CGPoint, harmless: Bool, all: Bool) -> Int?` (`all`: the whole window was read). One control inside another of the same name is one target, the inner one. The nearest wins only when it is harmless, at most 24 pt away, and the next is at least three times as far and 24 pt further. |
| `Input/AXTarget.swift` | `resolve` looks around the point first (`surroundings`: climbs from the hit, leaves out what is over 220 pt away), then in the whole window as today. A window too large to walk no longer ends the search. `Resolution.others`: the centres of controls with that name. |
| `Agent/Agent.swift` | Refusing an ambiguous click tells the model where each control of that name is. |
| `Agent/Executor.swift` | A drag is refused when either end is on Hover's panel or a hidden window, before the button goes down. |
| `bench/ground` | Wide screens, 2560 and 3440 points, to measure whether a sharper screenshot helps. `maxWidth` stays at 1120 until it does. |

Tests: `Tests/SelfTest/ControlChoice.swift`, `controlChoiceChecks()`, `dragEndChecks()`.

## C. Where a provider's model clicks

| File | What |
| --- | --- |
| `Model/ClickScale.swift` (new, Foundation) | `enum ClickScale: String { case grid, pixels, unit }`. `static func read(_ answers: [(x: Double, y: Double)]) -> ClickScale?` against the test picture's targets. `func onGrid(_ arguments: String, tool: String, picture: (width: Int, height: Int)?) -> String?`: nil when nothing changes. `static func size(ofJPEG: Data) -> (width: Int, height: Int)?`. |
| `Model/ServerRules.swift` | `ServerFacts.clicks: ClickScale`, stored as `pixelClicks` / `unitClicks`. |
| `Model/ServerCheck.swift` | After the tool test: two requests with a picture (1120 × 700, a red and a blue square) and Hover's own `click` tool. New result `.missesTarget`: the model cannot be used. |
| `Model/Holo.swift` | `ToolCall.placed: String?`: the arguments on the 0–1000 grid. `args` reads it first, `arguments` stays what the model wrote. Set where the client gives out a call, only when the user's own server answered. |
| `Model/HoloTools.swift`, `Agent/RiskJudge.swift` | A point off the grid by more than 10 is an error for the model, not a click at the edge. |
| `Sources/Hover/Setup/ModelPage.swift` | Says that the clicks were tested. |

Tests: `Tests/SelfTest/ClickScale.swift`, `clickScaleChecks()`, and more in `ServerRules.swift`, `Tools.swift`.

## How it is checked

Logic on Linux and macOS, everything compiled and self-tested on macOS by CI, then an adversarial review of the whole
change. Real voices, real clicks and a real provider need a person at a Mac: `HoverBench --voices`, `--ground` and
Settings → Model → Test.
