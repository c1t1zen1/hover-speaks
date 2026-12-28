# Ground test sets

Two sets for `HoverBench --ground`. Each task asks for one click. It counts as a hit if the click lands inside the target's box.

- `tasks.json`: real public pages (Wikipedia, GitHub, 2048) at 1920 and 1440 wide. Made by `make_tasks.py`.
- `wide.json`: one made-up desktop page, `wide.html`, at 2560x1440 and 3440x1440 (1x). It has 40 targets per picture, all small dense controls with 11 to 13 px text. Made by `make_wide.mjs`.

## Making the wide set

Needs the `playwright` package for node and its Chromium. Nothing is downloaded.

    node bench/ground/make_wide.mjs

This writes `wide-2560.png`, `wide-3440.png` and `wide.json` next to the script. A target is kept only if a click at the middle of its box reaches it, the box is fully on screen and at most 60x26 px, and its task text is unique. If any target fails, the script lists them, exits with an error and writes nothing.

To change the set, edit `wide.html` and run the script again.

## Comparing widths

Run the wide set at each width:

    HoverBench --ground bench/ground/wide.json --width 1120
    HoverBench --ground bench/ground/wide.json --width 1600
    HoverBench --ground bench/ground/wide.json --width 1920

The app uses the width in its `maxWidth` setting. Set it with:

    defaults write com.c1t1zen.hoverspeaks maxWidth -int 1600

The default is 1920; **Hover → Screenshot Size** changes it too. Also run `tasks.json` at the same width. Change `maxWidth` only if hits rise by at least 5 points on the wide set without a loss on `tasks.json`.

No results are recorded yet.

Each run needs an API key and makes one model call per target: 80 calls for `wide.json` and 30 for `tasks.json`.
