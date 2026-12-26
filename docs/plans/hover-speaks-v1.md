# Hover Speaks v1: design

What this version adds to H's Hover 0.1.9, from the research guide of 25 December 2026. It covers the guide's eight
"first version" features and the fixes they need. The "Next" and "Later" lists are out.

## Rules that do not bend

- Every existing safety check stays. Hover still asks before it sends, deletes, buys, publishes or calls.
- Hover's own voice can never answer its own question. Words that overlap its speech never count as a yes.
- A screenshot never goes to another company because the user's own server stopped answering.
- A result is reported as done only after it was read back.

## Speech

| Part | Behaviour |
| --- | --- |
| When | On by default. The first sentence starts as soon as it is complete, while the rest is still being written. |
| How much | `quiet`: questions and errors. `normal`: also a short answer (two sentences at most) and "Done". `chatty`: also the whole answer and a few words on each step. The full text is always on screen. |
| What | Answers to spoken and typed requests, questions, approvals, errors and finished actions. Markdown, addresses and code are never read out. |
| Voice | Apple's best installed voice for the language. If it makes no sound, a local voice (Phonon, Kokoro or Ming from MashMouth) takes over, and the other way round. |
| Stopping | Esc once, or a new request, silences Hover. Esc twice still stops the task. Cancelling a request cancels its speech. |
| Talking over it | Off until the echo test passes on this Mac's microphone and speakers. Then speech stops when the user starts to talk. |
| Microphone | One queue owns it: it reopens after the last queued sentence, never between two. |

An approval is read aloud. Its yes counts only if it starts after the question has ended. "No" and "stop" count at any time.

## Clicks and text

- A click in a text that already has the cursor moves the cursor. It is never dropped.
- An app that is slow to answer is not a button that changed: Hover asks again, then clicks if the picture still matches.
- `edit_text` replaces, deletes or inserts part of a text, by its exact words or by "last sentence", "last word", "last line"
  or the selection. It reads the text back before it says it is done. If the words are found twice, Hover asks which.
- "Undo that" takes back Hover's last text edit, or sends ⌘Z once to the app it last changed. It never undoes the user's own typing.

## Models

- A model page: H, a server on this Mac or network, or another OpenAI-style address with a key. Each has a connection test.
- An own server needs no H key, gets time to answer, and is never replaced by H unless the user allows it.
- Safety checks run with an own server too. When it cannot answer one, Hover asks the user.

## Cost and speed

Each finished task shows its time and cost, from the tokens the server reported. A model on this Mac shows "free".
An unknown price shows tokens, never a guess.

## Its own app

Name `Hover Speaks`, bundle id `com.c1t1zen.hoverspeaks`, links `hoverspeaks://`, its own settings, keys and logs, and no
update feed from H. It can sit beside H's Hover.

## How it is checked

Decisions live in files that need only Foundation, with tests that also run on Linux. Sound, Accessibility and windows are
compiled and tested on macOS. The echo test, real clicks and real voices need a person at a Mac.

## Where the build differs

Read from the code on 25 December 2026.

- **Normal** says the first two sentences of any answer, plus its closing question; a list in them adds up to five
  items, and a question about an order is said whole.
- **Voice**: the user can put a local voice first; Apple's then takes over when it makes no sound.
- **"No" and "stop"** are not heard while Hover reads with the microphone closed (the default). Esc and typing work.
- **A spoken yes** given with push-to-talk counts although it cut the question short: holding the key silences Hover.
- **Esc once** silences Hover; it is also ordinary input, so the task can pause for a moment.
- **Talking over it** also needs its switch on; the test holds for one microphone and speaker pair.
- **Words found twice**: Holo gets the places and either gives more words or asks the user.
- **Undo** presses ⌘Z only while the changed app and window are still in front.
- **Cost**: a model on this Mac or network shows "free on your server".

