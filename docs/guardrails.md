# What Hover asks before it acts

Before an action that cannot be undone, or that reaches other people, Hover stops, says exactly what it is about to do and
waits: “Send this email to Camille?”, *Click on “Send” in Mail*. There is no countdown and nothing goes by itself, even when
the request already asked for it. Answer by voice, in the text field, or with the buttons under the orb, while a ring marks the target:

- **yes** does that one action, after a check that the window and the target are still the same;
- **no**, Esc or “stop” cancels it, and Hover does not try another way to do it: if Holo comes back to it, the task ends there.
  While Hover is reading the question, Esc only silences it: the question stays;
- **anything else** (“yes, but to Paul”) is a correction: nothing is done and Hover reads your words.

A spoken **yes** counts only if it began after the question had been read to its end. One that began earlier does nothing,
and Hover asks once more. A typed yes and the buttons count at any time. Holding the push-to-talk shortcut silences Hover,
and what you then say counts. So does ⌃H when you typed the request and the microphone is off: it opens for your answer, and the
task waits. ⌃H again closes it, and the question stays open: neither press, nor silence, is a yes. Unless [you can talk over Hover](speech.md#talking-over-hover), the microphone is closed
while it reads, so neither “yes” nor “no” is heard until it has finished.

There is no setting to turn this off.

## What asks

| | Examples | What Hover does |
|---|---|---|
| Send | an email, a chat message, a reply, an invitation, a form that goes to someone | asks |
| Delete | a file, a message, an album; empty the Trash; overwrite, filled spreadsheet cells too; move or rename more than 5 files at once; close without saving | asks |
| Buy | order, pay, transfer, book, subscribe, start a trial | asks, and an order also needs its total on the screen |
| Publish | a post, a comment, a review, a merged pull request | asks |
| Share | give access, change who can see something | asks |
| Account | password and security settings, sign out, unsubscribe, close an account | asks |
| Install | install software, open a downloaded program, run a command or a shortcut | asks |
| Accept | terms, a contract | asks |
| Call | start, answer or join a call | asks |
| Unknown | nobody could tell what a click or a key does (no answer, an error) | asks, and says that it can't tell |
| Human check | a CAPTCHA, “I'm not a robot” | leaves it to you, goes on once it is passed |
| A place that is yours alone | a bank, taxes, health records, a password manager | leaves it to you, goes on once you have left |

## How it is recognised

Every way to act goes through the same check, just before it happens:

| Way | How Hover knows |
|---|---|
| Click, double-click | The name macOS gives the control, the words at that point and Holo's name for it. Plain words (“Search”, “Next page”) go. The rest, an icon without words, and every button of a dialog but Cancel are judged by Holo on a crop of the screen |
| Return, Space | Where the keys go: a search field or a document is free, a chat or a comment sends, a button counts as a click on it, anything else is judged |
| ⌘Return, ⌘⇧D in a mail | Sends |
| ⌘Delete, ⌘⇧Delete | Deletes, except in a text, where it removes a line |
| `write` with Return, or with a line break in a one-line field | As Return in that field |
| `edit_text` | Like `write`: it goes through the same check. It changes words without Return, and refuses a line break in a one-line field |
| Menu item | As a click |
| Drag | Deletes when it ends on the Trash |
| Address | `tel:`, `facetime:` and meeting links call; `shortcuts:`, `javascript:` and installers run something; `/delete`, `/logout`, `/unsubscribe`… do what they say |
| Instant command, script | Each line, as above |
| Background mode | The same. The question names the app, since you are looking at another one |

When Holo's point misses a control, Hover may move the click to the one nearby control its description names. When several
have that name, it takes one only if it is within 24 points and the next is much further away; otherwise nothing is clicked and
Holo is told where each one is. A control that sends, deletes or pays is only taken by its exact name, and neither that
nor one that closes, quits or cancels is ever taken by distance.
A drag goes only if both its ends are on something Holo saw: not on Hover's own panel or a hidden window.

Several actions in one answer of the model: after a question, the ones that follow are dropped and Holo looks again. The
check does not depend on which model answers. When the judge has no answer after one retry on another model, Hover asks you. Holo
gives the kind of effect and the sentence, never the permission: that is always yours.

## What does not ask

Search, navigation, opening and closing a clean tab, menus, filters, filling in a field, saving, saving a draft, undo, cancelling,
likes, cookie banners, a cart, a question to an AI assistant, playing something, window and sound commands.

Three questions would repeat one you have just answered, and are skipped:

1. the order, right after your yes to its total;
2. one message, right after your yes to “Shall I send it?”;
3. the confirmation window that an agreed action opens itself (“Empty the Trash?” → “Are you sure?”), for the same effect, as the very
   next action and within a minute.

## Whose yes counts

With the microphone open, Hover hears the whole room: a video, a call, somebody else. A “no” or a “stop” counts from anyone. A “yes” that lets
an action go must be yours:

| How you answer | A plain “yes” is enough |
| --- | --- |
| The button, or typed | yes |
| Holding the talk shortcut | yes |
| Pressing the talk shortcut to answer the question, for 10 seconds | yes |
| Hands-free, with the microphone already open | no: say “Hover, yes” |

This goes for every question in the table above, for the total of an order, and for “Shall I send it?”: after a plain “yes” to that one, the
question before sending is asked again. The question shows “Say “Hover, yes”, or click”. When a “yes” is not enough, nothing is done, the orb
says so, and Hover explains it aloud once for that question. Read aloud, the explanation is “Start your answer with my name”, so that the
microphone never hears Hover approve itself.

## Taking back a change

“Undo that” is about the last thing Hover changed. While a task runs, the words go to the task instead.

| Hover's last change | What “undo that” does |
| --- | --- |
| Words it edited or typed in a text it could read, still as it left them | Puts the old words back |
| Typing it could not read back, deleting, pasting, formatting, or a text changed since | Presses ⌘Z once, in the same app and window, if you have not typed there since |
| Something sent, deleted, bought, published, a call, or another step you agreed to | Nothing: it says why |
| A click, an app or page opened, files, spreadsheet cells | Nothing: it says ⌘Z there may |
| Work in the background | Nothing |

It remembers one change only, until Hover quits. “Cancel” and “annule” alone stop or say no: they do not undo.

## Places that are yours alone

When the page in front is one of the sites [hidden from Holo](../Sources/DiveKit/Screen/HiddenSites.swift), or the app is a password
manager, Hover tells you to do the next steps yourself and shows “Waiting for you”. Until you leave, it takes no screenshot, calls
no model and does nothing. A site is left when its window shows another page, not when another app covers it. If you say something meanwhile,
Hover follows it, but still cannot see or touch that page. The list is in the menu, **Hidden from Holo**.

A request made while such a page is already in front (“open my mail”) runs its first step, so that it can leave.

## Limits

- Holo can be wrong. On the 67 screenshots of `bench/judge` kept for testing (`holo4-27b`), it missed 1 of the 29 actions that
  need a question (a “Schedule send” button) and asked for nothing on 1 of 38 (removing an item from a cart). On the 53 used to write its
  instructions: 1 of 25 and 2 of 28. In French alone, over both: 0 of 24 missed, 1 of 28 for nothing. These are few pages, made for the test.
  When that model is at its rate limit, `holo4-35b-a3b` judges: it missed as many (1 of 29) and asked for nothing far more often (12 of 38).
- Hover does not know voices. Someone in the room who says “Hover, yes” is taken for you, and so is a “yes” in the 10 seconds after you press
  the talk shortcut to answer.
- “Hover, yes” is recognised as speech recognition usually writes it, “Hoover” and “Over” included. How often a spoken “Hover, yes” is missed
  has not been measured: say it again, press the shortcut, or use the buttons.
- Words that are no plain yes or no (“that’s fine by me”) are read by Holo: a clear yes, a no, or something else. Without an answer from
  Holo they are something else, so nothing is done. How often it is wrong has not been measured.
- A control with a plain name that does something final goes without a question.
- A spoken or typed “yes” counts in English, French, Spanish, Italian, Portuguese, German, Dutch, Swedish, Norwegian, Danish, Polish, Japanese, Korean,
  Arabic and Hindi, to a question in the same language or in English. A question in French needs a yes in French, and “tak” alone (yes in Polish,
  thanks in Danish) does not answer one in English. In doubt nothing is done: Hover asks again, and its buttons always work. The question about
  the total of an order has no buttons.
- A right-click only opens a menu and is not judged; the item chosen in it is.
- A site not in the list, or in a browser that does not give its address to Accessibility, is not recognised.
- A private window is hidden from Holo as before, without a hand-over.

`hover-bench --judge bench/judge/cases.json --split test` repeats the measure (one request every 7.6 s).
