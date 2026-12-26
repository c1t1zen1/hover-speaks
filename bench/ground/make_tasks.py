# Builds a grounding test set: real public pages rendered headless in the system Chrome, each
# target's box measured in the page (0-1000 grid of the screenshot). No login, no personal data.
# A box is the whole clickable control (a radio button with its label, not the label alone). It is kept
# only if it contains what it names: the control says the expected words, and a click at its middle and
# on its radio button or checkbox reaches that control.
# Writes the screenshots and tasks.json in the current folder. CHROME=path for another Chrome.
import json
import os
import sys
from playwright.sync_api import sync_playwright

CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
PAGES = [
    (
        "wiki",
        "https://fr.wikipedia.org/wiki/2048_(jeu_vid%C3%A9o)",
        [
            # Not #ca-edit: in French that is the next tab, "Modifier le code".
            ("Clique sur l'onglet Modifier", ("css", "#ca-ve-edit a")),
            ("Clique sur l'onglet Discussion", ("css", "#ca-talk a")),
            ("Clique sur le lien Créer un compte", ("css", "#pt-createaccount-2 a, #pt-createaccount a")),
            ("Clique sur le bouton Rechercher", ("css", "#searchform button")),
            ("Dans le sommaire, clique sur Développement", ("css", "#toc-Développement a")),
            ("Clique sur Voir l'historique", ("css", "#ca-history a")),
            (
                "Clique sur le bouton des langues (34 langues)",
                ("css", "#p-lang-btn-checkbox, #p-lang-btn label, .mw-interlanguage-selector"),
            ),
            ("Dans Apparence, choisis le thème Sombre", ("text", "Sombre")),
            ("Clique sur Taille du texte Grande", ("text", "Grande")),
        ],
    ),
    (
        "github",
        "https://github.com/apple/swift-argument-parser",
        [
            ("Click the Issues tab", ("css", "a[href='/apple/swift-argument-parser/issues']")),
            ("Click the Pull requests tab", ("role", "link", "Pull requests")),
            ("Click the Actions tab", ("role", "link", "Actions")),
            (
                "Click the Star button",
                ("css", "a[aria-label*='Star' i], button[aria-label*='Star' i], form button:has-text('Star')"),
            ),
            ("Click the Fork button", ("css", "a[aria-label*='Fork' i], a:has-text('Fork')")),
            ("Click the README.md file in the file list", ("rowlink", "README.md")),
            ("Click the Package.swift file", ("rowlink", "Package.swift")),
            ("Click the Sources folder", ("rowlink", "Sources")),
            ("Click the green Code button", ("css", "button:has-text('Code')")),
            (
                "Click the Go to file search box",
                ("css", "input[placeholder*='Go to file' i], button:has-text('Go to file')"),
            ),
        ],
    ),
    (
        "lichess",
        "https://lichess.org/",
        [
            ("Clique sur Jouer contre l'ordinateur", ("text", "Jouer contre l'ordinateur")),
            ("Clique sur Défier un ami", ("text", "Défier un ami")),
            ("Clique sur Créer une partie dans le salon", ("text", "Créer une partie")),
            ("Clique sur le menu PROBLÈMES", ("css", "#topnav section:nth-of-type(2) > a")),
            ("Clique sur CONNEXION", ("css", "a.signin, a[href*='/login']")),
        ],
    ),
    (
        "2048",
        "https://play2048.co/",
        [
            ("Click the New Game button", ("css", "button:has-text('New Game'), a:has-text('New Game')")),
        ],
    ),
]
VIEWPORTS = [("dell", 1920, 1080), ("mac", 1440, 900)]

# What each control says (its text, label, title or placeholder). "=" asks for exactly these words.
NAMES = {
    "Clique sur l'onglet Modifier": "=Modifier",
    "Clique sur l'onglet Discussion": "=Discussion",
    "Clique sur le lien Créer un compte": "Créer un compte",
    "Clique sur le bouton Rechercher": "Rechercher",
    "Dans le sommaire, clique sur Développement": "Développement",
    "Clique sur Voir l'historique": "historique",
    "Clique sur le bouton des langues (34 langues)": "langue",
    "Dans Apparence, choisis le thème Sombre": "=Sombre",
    "Clique sur Taille du texte Grande": "=Grande",
    "Click the Issues tab": "Issues",
    "Click the Pull requests tab": "Pull requests",
    "Click the Actions tab": "Actions",
    "Click the Star button": "Star",
    "Click the Fork button": "Fork",
    "Click the README.md file in the file list": "README.md",
    "Click the Package.swift file": "Package.swift",
    "Click the Sources folder": "Sources",
    "Click the green Code button": "Code",
    "Click the Go to file search box": "Go to file",
    "Clique sur Jouer contre l'ordinateur": "Jouer contre l'ordinateur",
    "Clique sur Défier un ami": "Défier un ami",
    "Clique sur Créer une partie dans le salon": "Créer une partie",
    "Clique sur le menu PROBLÈMES": "Problèmes",
    "Clique sur CONNEXION": "Connexion",
    "Click the New Game button": "New Game",
}

# The control around the element found, its box, what it says, and whether a click in the box reaches it.
CONTROL = """(found) => {
  const el = found.closest('a, button, label, input, select, summary, [role=button], [role=tab], [role=radio]') || found;
  const label = el.matches('label') ? el : el.labels && el.labels[0];
  const input = el.matches('input') ? el : label && label.control;
  const parts = [el, label, input];
  const toggle = input && ['radio', 'checkbox'].includes(input.type);
  if (toggle) parts.push(...input.parentElement.querySelectorAll('[class*=icon]'));
  const rects = parts.filter(Boolean).map((e) => e.getBoundingClientRect()).filter((r) => r.width > 1 && r.height > 1);
  if (!rects.length) return null;
  const x = Math.min(...rects.map((r) => r.left)), y = Math.min(...rects.map((r) => r.top));
  const right = Math.max(...rects.map((r) => r.right)), bottom = Math.max(...rects.map((r) => r.bottom));
  const reaches = (px, py) => {
    const hit = document.elementFromPoint(px, py);
    return !!hit && parts.filter(Boolean).some((p) => p.contains(hit));
  };
  const points = [[(x + right) / 2, (y + bottom) / 2]];
  if (toggle) {
    const r = input.getBoundingClientRect();
    points.push([r.left + r.width / 2, r.top + r.height / 2]);
  }
  const says = [el.innerText, el.value, el.getAttribute('aria-label'), el.title, el.placeholder,
    label && label.innerText, input && input.placeholder, input && input.getAttribute('aria-label')];
  return {x, y, width: right - x, height: bottom - y, reached: points.every((p) => reaches(...p)),
    says: says.filter(Boolean).map((s) => s.replace(/\\s+/g, ' ').trim())};
}"""


def names(box, expected):
    exact = expected.startswith("=")
    want = expected.lstrip("=").casefold()
    return any(want == s.casefold() if exact else want in s.casefold() for s in box["says"])


tasks = []
with sync_playwright() as p:
    proxy = os.environ.get("HTTPS_PROXY")
    browser = p.chromium.launch(executable_path=CHROME, headless=True, proxy={"server": proxy} if proxy else None)
    for vname, w, h in VIEWPORTS:
        ctx = browser.new_context(viewport={"width": w, "height": h}, device_scale_factor=1, locale="fr-FR")
        page = ctx.new_page()
        for name, url, targets in PAGES:
            try:
                page.goto(url, wait_until="domcontentloaded", timeout=30000)
                page.wait_for_timeout(2500)
            except Exception as e:
                print("skip", name, e, file=sys.stderr)
                continue
            shot = f"{name}-{vname}.png"
            page.screenshot(path=shot)
            for instruction, spec in targets:
                kind = spec[0]
                if kind == "css":
                    loc = page.locator(spec[1]).first
                elif kind == "role":
                    loc = page.get_by_role(spec[1], name=spec[2], exact=True).first
                elif kind == "text":
                    loc = page.get_by_text(spec[1], exact=True).first
                else:
                    loc = page.locator("a[title='%s'], a:text-is('%s')" % (spec[1], spec[1])).first
                try:
                    box = loc.evaluate(CONTROL, timeout=3000)
                except Exception:
                    box = None
                if not box or box["width"] < 2 or box["y"] + box["height"] > h or box["y"] < 0:
                    print("  no box:", name, vname, instruction, file=sys.stderr)
                    continue
                if not names(box, NAMES[instruction]) or not box["reached"]:
                    print("  wrong box:", name, vname, instruction, box["says"], box["reached"], file=sys.stderr)
                    continue
                g = [
                    box["x"] / w * 1000,
                    box["y"] / h * 1000,
                    (box["x"] + box["width"]) / w * 1000,
                    (box["y"] + box["height"]) / h * 1000,
                ]
                tasks.append(
                    {
                        "image": shot,
                        "task": instruction,
                        "box": [round(v, 1) for v in g],
                        "size": [round(box["width"]), round(box["height"])],
                    }
                )
        ctx.close()
    browser.close()
json.dump(tasks, open("tasks.json", "w"), indent=1, ensure_ascii=False)
print(len(tasks), "tasks")
