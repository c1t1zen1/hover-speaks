# Speech

[Hover](../README.md) · [User guide](usage.md) · [Build from source](development.md)

## How Hover speaks

Replies are spoken unless you turn off **Speak Replies** (Hover or Dock menu, menu bar icon, or **Settings → Voice**).
The full text is always on screen. Links, addresses and code are not read out. Typed requests get spoken replies too.

Real voices, local voices and talking over Hover are not yet tested on a real Mac.

### Voices

Hover speaks with the best voice of your Mac for the language of the reply. It can also use
[local voices](voices.md) that MashMouth downloaded; Kokoro needs `brew install espeak-ng`.
Choose a voice and its speed in **Settings → Voice** (the menu's **Voice** lists some of them). If the chosen kind of voice
makes no sound, the other kind says the sentence. Hover sends no text to a speech service to speak it.

Hover asks macOS for the sound of your Mac's voices in two ways. The first gives it piece by piece. If that gives no sound
within a second and a half, macOS's own `say` command reads the same sentence with the same voice, into a temporary file that
is deleted at once. After two such sentences in a row, `say` goes first for ten minutes, or until the first way is quicker again.
Its first sound comes a little later.
To see what each way does on your Mac, without playing anything, run `.build/swiftc/release/HoverBench --voices`.

### How much it says

| Setting | Hover says |
| --- | --- |
| Quiet | Questions and errors |
| Normal (default) | Also the first two sentences of an answer (and its question, if it ends on one), and “Done” |
| Chatty | Also whole answers, and a few words on each step |

A question before an action is said whole at every setting.

### Stopping it, and the microphone

- **Esc** once silences Hover; the task goes on. Like any key press, it can pause the task for a moment.
  **Esc** twice still stops the task.
- A new request silences it too, and so does holding the push-to-talk shortcut.
- While Hover speaks, the microphone is closed, unless you turned on talking over it and the echo test passed on the
  devices in use. So a spoken “stop” or “no” is not heard then: press Esc, or wait until it has finished.

### Talking over Hover

In **Settings → Voice**, run the echo test (stop listening first, turn the sound up and stay quiet, about ten seconds).
If Hover did not hear itself, you can switch on **Talk over Hover to stop it**. The result holds for that microphone and
speaker only. If Hover later takes its own voice for yours twice, the test no longer counts: run it again.

## Choose a speech engine

The engine is what turns your voice into text.

Select **Speech** in the Hover or Dock menu to change the transcription engine.

| Engine | Where audio goes | Setup |
| --- | --- | --- |
| ElevenLabs Scribe | ElevenLabs | The default once connected. Choose **Connect ElevenLabs** in setup or in **Vault**. |
| Gradium | Gradium | Choose **Connect Gradium** in **Vault** and paste a Studio key. Used when ElevenLabs is not connected, or when selected under **Speech**. |
| Parakeet | Stays on this Mac | Choose **On this Mac** and download the model (483 MB). No account or key. |
| Whisper large-v3 | Your GPU endpoint | [Set the server address](#gpu-whisper). |

While Hover runs on [a model server on this Mac](models.md#where-your-data-goes), ElevenLabs, Gradium and a Whisper on another machine are off.

Without a cloud connection or a custom endpoint, Parakeet transcribes on the Mac once it is downloaded.
The selected Holo model still receives the request text and relevant screen information.
The Vault's **Check** reports the region for Gradium. By default Gradium takes the nearest one, in Europe or in the
United States; [keeping audio in Europe](https://docs.gradium.ai/guides/data-residency.md) is an option of its paid plans.

## Languages

There is no language to set. Each sentence is recognised in the language you say it in, and Hover answers in that
language. **Hover → Spoken Input** can hold it to one language, if yours is often taken for another.

| | ElevenLabs Scribe | Gradium | Parakeet (this Mac) |
| --- | --- | --- | --- |
| English, French, German, Spanish, Italian, Portuguese, Dutch, Polish, Swedish, Finnish | Yes | Yes | Yes |
| Norwegian, Japanese, Korean, Arabic, Hindi | Yes | Yes | No |
| Language told by itself | Yes | Yes (`any`) | Yes |

Sources: [Gradium](https://docs.gradium.ai/guides/languages.md),
[Parakeet](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (it knows 25 European languages; Hover keeps to these ten, so a
short word is not heard as Russian or Greek), [Scribe](https://elevenlabs.io/docs/overview/capabilities/speech-to-text)
(over 90 languages).

“Stop”, “arrête”, “stopp”, “止めて” and their like stop Hover at once in all 15, when the microphone is open
(it is closed while Hover speaks, [see above](#stopping-it-and-the-microphone)). What Hover says by itself during a task
(“Waiting for you”, why it stopped) is in English or French; menus and settings are in English.

## Connect a speech account

Setup offers the model on this Mac, or ElevenLabs with your own account or key. To change it later or use Gradium,
open **Hover → Settings… → Vault**.

- **Connect ElevenLabs** opens the browser using the bundled [ElevenLabs CLI](https://elevenlabs.io/docs/eleven-agents/operate/cli).
  Review the permissions before approving. The CLI asks for access beyond transcription.
  If you prefer a restricted speech-to-text key, choose **Advanced** and paste it instead.
  Hover checks Scribe access before saving the connection. **Disconnect** removes this
  app’s local session. It leaves other ElevenLabs logins alone.
- **Connect Gradium** opens [Gradium Studio](https://studio.gradium.ai/). Create a personal API key,
  return to the Vault, paste it and choose **Save**. If you already have a key, choose **Advanced**
  to skip the browser. Hover checks the connection without sending microphone audio.
- **Replace** checks a new speech key before replacing the saved one.
  **Remove** deletes the local key. To revoke the key, use the provider’s dashboard.

The selected speech service receives your audio during dictation and may charge your account.
Choose **Speech → On this Mac** to use local dictation.

## On this Mac

[Parakeet TDT 0.6b v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (NVIDIA, CC BY 4.0) turns your
voice into text on your Mac, in [ten languages](#languages). It shows the words while you speak and works without internet.
The Holo model still needs a connection.

Choose **Download** in setup or in **Hover → Settings… → Vault**. Hover downloads
[FluidInference’s Core ML version](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml) from Hugging Face
to `~/.cache/parakeet`, checks every file, then macOS prepares it once, which can take a minute.
**Remove** in the Vault deletes it.

Parakeet works best on sentences. It can mishear a single word such as “up”, more often in French.

## Hands-free checks

A model checks whether a sentence was directed at Hover. It is the one on the server chosen in
[Settings, Model](models.md): H, or yours.
The app can prepare a response while it waits. A failed check drops that turn.
For a minute after Hover asks you something, the check also gets that question, so a short answer such as a name counts.
Sentences begun in the first 30 seconds after you open the microphone skip it: you have just turned to Hover.
So does the next sentence in the 30 seconds after a request ends. A sentence taken this way does not open another 30 seconds, so
talk in the room cannot keep Hover going. After the question about the total of an order, what you say is always checked,
and a “yes” must name Hover: “Hover, yes” ([whose yes counts](guardrails.md#whose-yes-counts)).
A sentence that begins with Hover’s name skips the check too: “Hover, open my mail”.

When Hover does nothing about a sentence, it says why:

| The check | What Hover shows | To have it done |
| --- | --- | --- |
| Confident that it was for someone else (under 0.2) | “Not for me, I think” in the orb, without the words | Say it again: Hover asks |
| Not sure (0.2 to `addressedThreshold`) | “Are you talking to me?” with the words | Say “yes”, say it again, or click |
| No answer from the model | “I couldn’t check that this was for me” with the words | Say “yes”, say it again, or click |

A “yes” counts for 12 seconds, whoever says it, and the same words again for 30. Risky actions still ask first.
While a question about an order or a sensitive action waits for its own “yes”, Hover does not ask this one.
A single word, and any sentence after two questions in a row without an answer, only get a few words in the orb.
The same goes for what is said during a task, which goes on meanwhile.

Push-to-talk and explicit wake word mode skip this extra call.
Stop remains immediate while the microphone is open. If the connection to the speech service was lost, Hover connects again and sends the recording of
what you just said; it reports an error only when that fails too. Speech hints use built-in terms and vocabulary you supply.

## GPU Whisper

Use an OpenAI-compatible Whisper server. These commands select the default local tunnel.

```bash
defaults write com.c1t1zen.hoverspeaks whisperURL http://127.0.0.1:18004/v1
defaults write com.c1t1zen.hoverspeaks speechEngine whisper-gpu
```

Whisper receives the audio and returns the final words for utterances up to 30 seconds.
Parakeet, when downloaded, displays interim words and gives the final ones if the server does not answer.
Use `defaults delete com.c1t1zen.hoverspeaks speechEngine` to restore automatic selection.

## Speech detection

[Silero VAD](https://github.com/snakers4/silero-vad) (MIT) comes with Hover and is on by default. It runs on your Mac and
filters out music and other sustained sounds. It checks every 32 ms, with a threshold of 0.6 for speech and 0.45 for
continuing speech. Hover still checks loudness and onset time, and leaves out voices much quieter than yours: it learns
your level on each microphone. If it heard a voice but nobody
close enough until you stopped listening, it forgets that level: press ⌃H again and it learns it anew.

`uv run scripts/silero-vad.py` makes the model again from the published weights and compares the two.
To go by loudness alone, run this command and restart Hover:

```sh
defaults write com.c1t1zen.hoverspeaks sileroVAD -bool NO
```

### Smart Turn (experimental)

Smart Turn also runs locally, and is off by default. Its installer converts published weights to Core ML, checks the
output and installs the model under `~/.cache`. If the model is missing or fails to load, the usual timing still works.

[Smart Turn v3.2](https://github.com/pipecat-ai/smart-turn) (BSD 2-Clause) uses intonation and pace
to tell finished requests from unfinished ones without Scribe. The usual 550 ms pause becomes 1.1 s
when the request sounds unfinished and 350 ms when it sounds finished, unless its last words call for
more ("and", "the", "uh"). Requests under 0.7 s keep their original timing. Check `smartTurn` in the
task log to review predictions.

```sh
uv run scripts/smart-turn.py
defaults write com.c1t1zen.hoverspeaks smartTurn -bool YES
```

To disable it, repeat the `defaults write` command with `NO` and restart the app.

The end of a spoken turn is soft, with or without these models. Holo starts on the request at once,
but its first action waits `turnSettleMs` (400 ms, less than Holo's usual time to a first action). If
you speak again before that, the call is dropped and the next words join the request; a cough or a
click puts the request back as it was. On 80 human clips of the Smart Turn test set replayed through
`hover-bench --ears`, this cuts requests split in two from 15 to 5 without the models, and with
Silero and Smart Turn ends finished requests about 0.17 s sooner (median) with 7 split against 15.
