# Security policy

Hover Speaks sees your screen, hears your requests, and clicks and types on your Mac. A security problem in it can expose
what is on screen or make it act where it should not, so reports need private handling. It is an independent fork of H
Company's Hover: H does not handle reports about it.

## Report a vulnerability

Do not put the details in a public issue or pull request.

- Open a [private GitHub security advisory](https://github.com/c1t1zen1/hover-speaks/security/advisories/new). If that page
  is not available, open an issue that only asks for a private way to report.
- A problem in H's services (sign-in, the Models API) or in H's own Hover goes to H, at
  [compliance@hcompany.ai](mailto:compliance@hcompany.ai).

Include the version (**Hover Speaks → About Hover Speaks**), your macOS version, the steps to reproduce, the impact, and a
proof of concept when possible. For a question about the personal data H processes, write to
[privacy@hcompany.ai](mailto:privacy@hcompany.ai).

Only the current `main` gets security fixes.

## What we want to hear about

- A web page, document, message or link that makes Hover act without the user's request, or skip a confirmation.
- Screen content, audio or keys that leave the Mac when Hover says they stay.
- A window on the **Hidden from Holo** list that still reaches a screenshot.
- A way for another program or account on the Mac to read Hover's keys.
- A problem in how the app is signed, packaged or updated.

A model that misreads a screen or clicks the wrong thing with no attacker involved is a bug: open a normal issue.

## Current security boundary

- **What leaves the Mac.** When you type or say a request, Hover sends your words, and screenshots and text from your
  screen, to H's Models API: on H's European server if your account has access to it, otherwise on the one in the US.
  When the European server fails or is too slow, requests go to the US one for ten minutes, without a message.
  With ElevenLabs or Gradium, your audio goes to that company. With the voice model on the Mac, it stays there.
- **Updates.** Hover Speaks has no update feed: it does not ask for, download or install new versions.
- **How long it is kept.** H deletes screenshots once processed, and your requests and what Hover did after 30 days, or
  90 days outside the European Economic Area ([privacy policy](Resources/Legal/privacy-policy.md)). Audio sent to
  ElevenLabs or Gradium follows that company's own rules.
- **Hidden from Holo.** Password managers, private browser windows, notifications, and pages from a list of password,
  bank, tax and health sites are cut out of screenshots before anything is sent. Other apps and sites are not hidden:
  keep sensitive content out of view.
- **Actions.** Hover asks, and waits for your yes, before what it recognises as sending, deleting, buying, publishing,
  sharing, installing or calling, and before a click or key it could not judge. An order also needs your yes to the total
  it read to you. Recognition is not perfect ([limits](docs/guardrails.md#limits)). Moving the pointer, scrolling,
  clicking or typing pauses a task on your screen, and **Esc** twice stops it.
- **Instructions on screen.** Hover is built to follow your request, not text it reads on a page. This protection is
  not complete: a page or message can still mislead the model. Supervise tasks, above all on content you do not trust.
- **Links.** Any page or app can open a `hoverspeaks://` link. By default a link can only offer a task, which you read in
  full and accept before it runs, show the text field, or stop a task. Links that start work directly are off unless
  you turn on `allowURLControl`.
- **Keys.** Your H key and voice keys are saved in `~/Library/Application Support/com.c1t1zen.hoverspeaks/vault.sealed`,
  readable by your macOS user only (mode 0600) and left out of backups. The file is encrypted with a key made by your
  Mac's Secure Enclave: a copy of it does not open on another Mac. Hover does not use Keychain. A program running as your
  user could still ask the Secure Enclave to open it.
- **Uninstalling.** **Uninstall Hover Speaks…** deletes its keys, settings, notes, logs and the voice model (kept if H's Hover is
  on the Mac), and removes its permissions. Dragging the app to the Trash leaves them: macOS does not tell Hover.
- **Logs.** Task logs are written to `~/Library/Logs/Hover Speaks/` and stay on your Mac. By default they hold timings,
  command names and errors, not your words or screenshots. **Hover → Record Tasks on This Mac** (or `logLevel debug`)
  adds both, with each request sent to Holo and its answer, until you turn it off. Hover erases a recording older than
  3 days when it starts. Keys are never logged.
- **The app.** You build and sign it yourself, with the hardened runtime. It asks macOS for Accessibility, Screen Recording and
  Microphone access.
