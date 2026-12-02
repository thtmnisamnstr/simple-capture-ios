"""Checks the iPhone and iPad App Store text in appstore/ios/ (docs/PLAN.md M11.3).

Run: python3 -I appstore/ios/check.py [--release]
Standard library only. Modelled on engine/appstore/check.py (the Mac listing's checker).
--release also fails while the shared subtitle still claims screen recording (trap 33).
"""

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent

LIMITS = {
    "description.txt": 4000,
    "keywords.txt": 100,
    "promotional_text.txt": 170,
    "review_notes.txt": 4000,
}
URLS = ("support_url.txt", "marketing_url.txt")
APP_NAME = "simple-capture"

FORBIDDEN = re.compile(
    r"\b(?:beta|x264|x265|gifski|price[sd]?|pricing|testflight)\b|\$\d"
    r"|(?<![\w-])free(?![\w-]| (?:disk )?space\b)",
    re.IGNORECASE,
)
OTHER_PLATFORMS = re.compile(r"\b(?:Windows|Linux|Android)\b")
NOT_ON_THE_PHONE = re.compile(r"\b(?:WebM|WebP|AV1|ProRes|VP8|VP9|system audio)\b", re.IGNORECASE)
NETWORK_CLAIM = re.compile(r"\bno network\b|\bnever (?:uses|touches) the network\b|\boffline\b", re.IGNORECASE)
MARKDOWN = re.compile(r"(^#|\*\*|__|\[[^\]]+\]\()", re.MULTILINE)
BULLETS = re.compile(r"^\s*[-*] ", re.MULTILINE)
EMAIL = re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+")
PHONE = re.compile(r"\+?\d[\d ().-]{8,}\d")

# The app edits screen recordings made with the system's recorder; it never records the screen
# itself (trap 33). A match is allowed only when the sentence negates it ("does not record the
# screen") or names the built-in recorder.
SCREEN_CLAIMS = [
    re.compile(
        r"\b(?:record|records|recording|capture|captures|capturing|grab|grabs)\s+"
        r"(?:of\s+)?(?:(?:your|the|a|an|its|any|whole|entire)\s+)*(?:(?:iphone|ipad|device|phone)(?:'s)?\s+)?"
        r"(?:screen|display)\b",
        re.IGNORECASE,
    ),
    re.compile(r"\bscreen[ -]?(?:recorder|capture|grabber)s?\b", re.IGNORECASE),
    re.compile(r"\bscreen[ -]?cast(?:s|ing|er)?\b", re.IGNORECASE),
    re.compile(r"\bscreen recording (?:app|tool|software)\b", re.IGNORECASE),
]
NEGATION = re.compile(r"\b(?:not|never|doesn't|does not|cannot|can't|won't)\b", re.IGNORECASE)
BUILT_IN = re.compile(r"built[- ]in\s+$|^\s+built into\b", re.IGNORECASE)


def text(path: Path) -> str:
    return path.read_text(encoding="utf-8").strip()


def sentence_around(t: str, start: int, end: int) -> tuple[str, str]:
    left = max(t.rfind(".", 0, start), t.rfind("\n", 0, start), t.rfind("?", 0, start)) + 1
    stops = [i for i in (t.find(".", end), t.find("\n", end), t.find("?", end)) if i != -1]
    right = min(stops) if stops else len(t)
    return t[left:start], t[end:right]


def screen_claims(t: str) -> list[str]:
    found = []
    for rule in SCREEN_CLAIMS:
        for m in rule.finditer(t):
            before, after = sentence_around(t, m.start(), m.end())
            if NEGATION.search(before):
                continue
            if "recorder" in m.group(0).lower() and (BUILT_IN.search(before) or BUILT_IN.search(after)):
                continue
            found.append(m.group(0))
    return found


def check_text(name: str, t: str) -> list[str]:
    problems = []
    for rule, why in (
        (FORBIDDEN, "a word the store listing must not use"),
        (OTHER_PLATFORMS, "another platform"),
        (NOT_ON_THE_PHONE, "something the phone app does not do"),
        (NETWORK_CLAIM, "a network claim; say the app never connects to the internet"),
    ):
        bad = sorted({m.group(0) for m in rule.finditer(t)})
        if bad:
            problems.append(f"{name}: contains {', '.join(map(repr, bad))} ({why})")
    claims = screen_claims(t)
    if claims:
        problems.append(
            f"{name}: claims the app records the screen: {', '.join(map(repr, sorted(set(claims))))}; "
            "say it edits recordings made with the iPhone's or iPad's built-in screen recorder"
        )
    if MARKDOWN.search(t):
        problems.append(f"{name}: looks like Markdown")
    if name != "review_notes.txt" and BULLETS.search(t):
        problems.append(f"{name}: has list bullets")
    if EMAIL.search(t) or PHONE.search(t):
        problems.append(f"{name}: contains contact details; enter them in App Store Connect")
    return problems


def check_locale(loc: Path) -> tuple[list[str], dict[str, int]]:
    problems: list[str] = []
    counts: dict[str, int] = {}
    for p in sorted(loc.iterdir()):
        if not p.name.startswith(".") and p.name not in LIMITS and p.name not in URLS:
            problems.append(f"{p}: unknown file")
    texts = {}
    for file, limit in LIMITS.items():
        p = loc / file
        if not p.is_file():
            problems.append(f"{p}: missing")
            continue
        t = texts[file] = text(p)
        counts[f"{loc.name}/{file}"] = len(t)
        if not t:
            problems.append(f"{p}: empty")
        if len(t) > limit:
            problems.append(f"{p}: {len(t)} characters, limit {limit}")
        problems.extend(f"{loc / q}" for q in check_text(file, t))
    if "keywords.txt" in texts:
        problems.extend(f"{loc}/{q}" for q in keyword_problems(texts["keywords.txt"]))
    for file in ("description.txt", "review_notes.txt"):
        if file in texts and "never connects to the internet" not in texts[file]:
            problems.append(f"{loc / file}: must say the app never connects to the internet")
    notes = texts.get("review_notes.txt", "")
    if notes and not ("Local Network" in notes and "Settings > Copy to Mac" in notes):
        problems.append(f"{loc}/review_notes.txt: must say the Local Network prompt comes only from Settings > Copy to Mac")
    if "description.txt" in texts and "built into your iPhone or iPad" not in texts["description.txt"]:
        problems.append(f"{loc}/description.txt: must say it edits recordings from the built-in screen recorder")
    for file in URLS:
        p = loc / file
        if not p.is_file():
            problems.append(f"{p}: missing")
        elif not re.fullmatch(r"https://\S+", text(p)):
            problems.append(f"{p}: not an https URL")
    return problems, counts


def keyword_problems(t: str) -> list[str]:
    problems = []
    words = [w.strip() for w in t.split(",")]
    if any(not w for w in words):
        problems.append("keywords.txt: empty keyword")
    if re.search(r"\s,|,\s", t):
        problems.append("keywords.txt: no spaces after commas (they count towards the 100)")
    if len({w.lower() for w in words}) != len(words):
        problems.append("keywords.txt: repeated keyword")
    if any(APP_NAME in w.lower() for w in words):
        problems.append("keywords.txt: repeats the app name")
    return problems


def shared_subtitle_problem() -> str | None:
    """The name and subtitle belong to the app record that the Mac listing shares (trap 33)."""
    p = REPO / "engine" / "appstore" / "metadata" / "en-US" / "subtitle.txt"
    if not p.is_file():
        return None
    t = text(p)
    claims = screen_claims(t)
    if claims:
        return (
            f"the shared subtitle {t!r} ({p.relative_to(REPO)}) claims screen recording; the owner "
            "changes it in the desktop repo and App Store Connect before the first iOS submission"
        )
    return None


def version_problem() -> str | None:
    spec = (REPO / "app" / "project.yml").read_text(encoding="utf-8")
    m = re.search(r'MARKETING_VERSION:\s*"([^"]+)"', spec)
    if not m:
        return "app/project.yml: no MARKETING_VERSION"
    changelog = REPO / "CHANGELOG.md"
    if not changelog.is_file():
        return "CHANGELOG.md: missing"
    if not re.search(rf"^## {re.escape(m.group(1))}\b", changelog.read_text(encoding="utf-8"), re.MULTILINE):
        return f"CHANGELOG.md: no '## {m.group(1)}' section for app/project.yml's MARKETING_VERSION"
    return None


def main() -> int:
    ap = argparse.ArgumentParser(description="Checks the iPhone and iPad App Store text in appstore/ios/.")
    ap.add_argument("--release", action="store_true", help="also fail on the shared subtitle (trap 33)")
    args = ap.parse_args()
    problems: list[str] = []
    counts: dict[str, int] = {}
    locales = sorted(p for p in (ROOT / "metadata").iterdir() if p.is_dir())
    if not locales:
        problems.append("metadata: no locales")
    for loc in locales:
        p, c = check_locale(loc)
        problems += p
        counts |= c
    v = version_problem()
    if v:
        problems.append(v)
    for key, n in counts.items():
        print(f"{n:5d}  {key}")
    sub = shared_subtitle_problem()
    if sub:
        if args.release:
            problems.append(sub)
        else:
            print(f"warning: {sub}", file=sys.stderr)
    for p in problems:
        print(f"error: {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
