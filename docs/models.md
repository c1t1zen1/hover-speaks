# Models and endpoints

[Hover](../README.md) · [Benchmarks](development.md#benchmark) · [Speech options](speech.md)

Choose who runs the model in Settings, Model:

| Choice | What it is | Where requests and screenshots go |
| --- | --- | --- |
| H Models | The default. Holo 4 through the [H Models API](https://platform.hcompany.ai/settings/api-keys), signed in with H | H |
| On this Mac or your network | An OpenAI-compatible server you run (llama.cpp, vLLM, LM Studio, MLX, Ollama) | That server only |
| Another provider | An OpenAI-style address with a key | That provider only |

Press Test, then Use. A change applies from your next request; a task under way finishes on the server it began with.

## H Models

When a model is at its rate limit, refuses a request or is slow to start answering, Hover asks the next one:

| Order | Model | What it is |
| --- | --- | --- |
| 1 | `holo4-27b-hover` | Holo 4 27B, served for Hover |
| 2 | `holo4-27b` | The same model, on the endpoint open to every H Models user |
| 3 | `holo4-35b-a3b` | Another size of Holo 4. It reads the screen less well, so it never writes the answer to a question asked during a task |

## Your own server

The model must read pictures and call tools:

- llama.cpp: `llama-server -m model.gguf --mmproj mmproj.gguf --jinja`
- vLLM: add `--enable-auto-tool-choice --tool-call-parser qwen3_coder` (the parser that fits your model)

No H account is needed. Hover uses that one model, with no per-minute limit and no race between models.

**Test** sends no picture of your screen. It asks for the list of models, then for a tool call, then for a click on two coloured
squares of a drawn picture. Models count positions in different ways: from 0 to 1000 as Hover asks, in pixels of the picture, or
from 0 to 1. Hover notes which one yours uses and converts its clicks before any safety check. A model that misses the squares
cannot be chosen: it would click in the wrong place. If you chose your model before this test existed, or set it from a terminal,
press Test and Use once: until then its clicks are read on the 0 to 1000 scale. The code that a model writes for its own tools
always uses that scale. A server that shrinks pictures before the model sees them can shift pixel positions a little.

- **Addresses.** `http` is accepted for this Mac and private network addresses (and names such as `jetson.local`). Elsewhere it must be `https`.
  A redirect to another server is not followed.
- **Key.** Saved in the Vault for that address, and sent to that server only. Your H key is only sent to H.
- **Failures.** A request that fails on your server fails, and Hover says why. Nothing goes to H, unless you turn on
  "Use H when my server does not answer (sends your screen to H)". Then, when your server does not answer or replies 404 or 5xx,
  requests and screenshots go to H with `holo4-27b-hover` (`hFallbackModel`) for a minute. This needs your H account.
- **Time.** Your server has 300 seconds to start answering (`ownServerTimeout`); Hover says it is waiting.

### Where your data goes

| Address | What Hover sends |
| --- | --- |
| This Mac: `127.0.0.1`, `localhost` or `::1` | **Nothing leaves this Mac** |
| Any other machine | Your words, screen images and screen text go to that machine, and nothing to H. Over `http`, they are not encrypted |

This table holds while "Use H when my server does not answer" is off, as it is by default. With it on, Hover can call H,
and the services listed below stay open.

macOS blocks `http` to a domain name: use `https`, or the IP address or `.local` name of the machine.

With a server on this Mac, Hover closes everything else it could send:

- no call to H: no model, sign-in or key check;
- no ElevenLabs or Gradium, even if they are connected: your voice is transcribed by [the model on this Mac](speech.md#on-this-mac);
- no address read by [a tool Holo made](../README.md#reference);
- no automatic update check. Hover Speaks has none anyway, unless you build it with an update feed of your own.

Requests to the server ignore the proxy of the network settings, and Hover does not follow a redirection to another machine.

Three things stay outside of this:

- the websites and apps Hover uses for you are online as usual;
- the voice model is downloaded once from Hugging Face, when you choose **Download**;
- Hover cannot see what your server does. An address on this Mac that leads elsewhere (an SSH tunnel, a cloud model in
  Ollama) sends your data there.

### From Terminal

The same settings, then relaunch Hover:

```bash
defaults write com.c1t1zen.hoverspeaks baseURL http://127.0.0.1:8080/v1
defaults write com.c1t1zen.hoverspeaks model my-model
defaults write com.c1t1zen.hoverspeaks ownServerTimeout -int 600
defaults write com.c1t1zen.hoverspeaks fallbackToH -bool YES
```

`HOLO_BASE_URL` and `HOLO_BASE_KEY` in `.env.holo` still work. The key is only sent to that address.

To restore the defaults, choose H Models on the Model page, or:

```bash
defaults delete com.c1t1zen.hoverspeaks baseURL
defaults delete com.c1t1zen.hoverspeaks model
```

## Checks, and what they send

Short calls run beside a task. They go to the same model server as the task: H, or yours.

| Check | When | What it sends |
| --- | --- | --- |
| What an action would do | Before a click or keys that may send, delete, buy, publish or call | The request, the action, a crop of the screen around it |
| Is this for Hover | Hands-free listening | The words heard, the app in front, the last request, Hover's question |
| Words during a task | You speak or type while it works | The words, the task, the app in front |
| Is this a yes | You answer a question in your own words | The question and your words |
| What the request asks | Each request | The request |
| Was it done, and was anything guessed | Some tasks, at the end | The request, the screen or the notes, the draft answer |
| Is this the right control | Background Task, on a toggle | The request and the control names |

On your own server, Hover asks for the token probabilities (`logprobs`), and finds out once whether the server gives them. If it does
not, Hover asks for a one-word answer. A bare word cannot show how sure the model is, so it never approves an action: you are asked.
Each check has longer than on H (a quarter of `ownServerTimeout`: 75 seconds by default). With no usable answer, Hover takes the safe side: it asks you before an
action, and leaves a sentence heard hands-free alone and says so. Words typed or said during a task then follow simple word rules.

With "Use H when my server does not answer" on, the steps of a task, the check of an action and the other checks that use a tool
can go to H too.

See the [benchmark guide](development.md#benchmark) and the [model evaluation suite](../bench/models/README.md)
to compare models.
