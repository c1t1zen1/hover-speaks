# Local voices

Hover Speaks can speak with voice models that [MashMouth](https://github.com/c1t1zen1/MashMouth) has already put on this Mac.
Everything stays on the Mac. Hover downloads nothing and changes nothing in MashMouth's folders.
Local voices are not yet tested on a real Mac.

## What you need

1. MashMouth's voice engine. In MashMouth, open the voice model list and press **Install engine**.
2. At least one of these models, downloaded in MashMouth:

| Model | Voices | Languages in Hover |
| --- | --- | --- |
| Phonon 31M | 14 | English |
| Kokoro 82M | 49 | English, Spanish, French, Hindi, Italian, Portuguese, Chinese |
| Ming 3.0 TTS 0.5B | 4 | English |

3. For Kokoro only, eSpeak NG: `brew install espeak-ng`. Without it Kokoro is not offered.

For English, Hover takes Phonon first, then Kokoro, then Ming. For another language it takes the first of them that has a voice for it.
With no such voice, for example in German or Japanese, there is no local voice.
A voice you chose is used for its own language; a sentence in another language goes to a voice of that language.

The speed setting changes Kokoro only. Phonon and Ming have no speed control.

Ming's other voices in MashMouth copy sound clips inside the MashMouth app, so Hover does not list them.

## How to check it

1. Open Hover's voice settings. The voices of each complete model are listed with the model's name.
2. Play one. The first time takes longer, while the model loads.
3. To see the speed, run `log stream --predicate 'eventMessage CONTAINS "Local voice"'` in Terminal before you play it.
   Hover notes, once per model, the seconds to the first sound and how many times faster than real time it was.
   A model slower than real time says so next to its voices.

If no voice is listed, look for these files.

## Where the files are

| What | Where |
| --- | --- |
| MashMouth's folder | `~/MashMouth` (or `MASHMOUTH_HOME`) |
| Its settings | `~/MashMouth/settings.json`: `modelsDir` and `engine.serverPath` are followed, and `engine.backend` |
| Models | `~/MashMouth/Models/phonon`, `kokoro` and `ming3` |
| Engine | `~/MashMouth/Engines/audiocpp/v0.9.8/audiocpp_server` |
| eSpeak NG | `/opt/homebrew/lib`, `/usr/local/lib` or `/opt/local/lib` |
| The engine's log | `HoverSpeaks-voices/engine.log` in the Mac's temporary folder (`echo $TMPDIR`), new at each start |

A model is offered only when every one of its files is there. Hover knows engine version v0.9.8: if a later MashMouth installs another,
set `engine.serverPath`, or update Hover.

## What runs

Hover starts its own copy of the engine when it first needs it, on a port that only this Mac can reach, without the engine's web page,
with one model at a time. It ends it after 10 idle minutes, when Hover quits, and also if Hover crashes. It never touches a server that
MashMouth started. If both run, each holds its own model in memory.

Hover does not run the engine, or give it eSpeak, from a place that other users of the Mac can change.
The engine gives the whole of what it was asked at once. So when Hover begins to speak, a long sentence is made in two parts: its first clause,
and the rest while that plays. The sentences after it are made while the one before plays.

Phonon and Kokoro run on the processor, Ming on the graphics chip. The graphics chip is faster while it is free, but another app that keeps it
busy (a render, a game) makes a voice wait. On an M5 Max, from the request to the first sound of a sentence of 155 characters:

| Voice | Graphics chip, free | Graphics chip, busy | As Hover does it now, free | Busy |
| --- | --- | --- | --- | --- |
| Kokoro | 0.41 s | 7.27 s | 0.42 s | 0.44 s |
| Phonon | 0.29 s | 4.97 s | 0.26 s | 0.33 s |

A sentence too short to be cut takes a little longer than on a free graphics chip: 0.69 s against 0.16 s for 53 characters with Kokoro.
Other Macs have not been measured. To choose yourself, set `engine.backend` in MashMouth's settings to `metal` or `cpu`: Hover follows it.
