"""Checks the iPhone and iPad App Store text in appstore/ios/ (docs/PLAN.md M11.3).

Run: python3 -I appstore/ios/check.py [--release]
Standard library only. Modelled on engine/appstore/check.py (the Mac listing's checker).
--release also fails when the shared name or subtitle (desktop repo, through the engine pin) breaks
a rule.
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

# iOS has no API to record one app or window (ADR-058), and the app has no cloud or account.
UNTRUE_CLAIMS = [
    (
        re.compile(
            r"\b(?:record|records|recording|capture|captures|capturing)\s+(?:(?:just|only)\s+)?"
            r"(?:(?:a|one|a\s+single|any\s+single|an\s+individual|a\s+specific|single|individual)\s+(?:app|application|window)\b"
            r"|(?:apps|applications|windows)\b)",
            re.IGNORECASE,
        ),
        "the phone records the entire screen or a selection, never one app or window",
    ),
    (
        re.compile(r"\b(?:i?cloud|(?<!in )sync(?:s|ed|ing)?|(?<!broadcast )upload(?:s|ed|ing)?|live[- ]?stream(?:s|ed|ing)?|sign[- ]?in|log[- ]?in)\b", re.IGNORECASE),
        "an internet, cloud or account feature the app does not have",
    ),
    (
        re.compile(
            r"\b(?:best|ultimate|revolutionary|world['\u2019]s|number one|seamless(?:ly)?|effortless(?:ly)?|magic(?:al)?"
            r"|amazing|stunning|incredible|blazing|lightning[- ]fast|AI)\b|#1",
            re.IGNORECASE,
        ),
        "a hype word",
    ),
]
NEGATION = re.compile(r"\b(?:no|not|never|without|doesn't|does not|don't|do not|cannot|can't|won't)\b", re.IGNORECASE)
# Apple trademarks belong in the description, not in keywords (App Review guideline 2.3.7).
KEYWORD_TRADEMARKS = re.compile(
    r"\b(?:apple|iphone|ipad|ipados|ios|mac|macos|airdrop|facetime|imovie|final cut|dynamic island|handoff|icloud)\b",
    re.IGNORECASE,
)


def text(path: Path) -> str:
    return path.read_text(encoding="utf-8").strip()


def sentence_around(t: str, start: int, end: int) -> tuple[str, str]:
    left = max(t.rfind(".", 0, start), t.rfind("\n", 0, start), t.rfind("?", 0, start)) + 1
    stops = [i for i in (t.find(".", end), t.find("\n", end), t.find("?", end)) if i != -1]
    right = min(stops) if stops else len(t)
    return t[left:start], t[end:right]


def untrue_claims(t: str) -> list[tuple[str, str]]:
    """Each claim the phone app cannot keep, with why. A match negated earlier in its sentence
    ("no account, no sign-in") is allowed."""
    found = []
    for rule, why in UNTRUE_CLAIMS:
        for m in rule.finditer(t):
            before, _ = sentence_around(t, m.start(), m.end())
            if NEGATION.search(before):
                continue
            found.append((m.group(0), why))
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
    for claim, why in sorted(set(untrue_claims(t))):
        problems.append(f"{name}: contains {claim!r} ({why})")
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
    if notes:
        for needed, why in (
            ("Local Network", "say when the Local Network prompt appears"),
            ("Your Devices", "say that Your Devices needs a second device"),
            ("broadcast upload extension", "explain the broadcast upload extension"),
            ("UIBackgroundModes audio", "justify the audio background mode"),
        ):
            if needed not in notes:
                problems.append(f"{loc}/review_notes.txt: must contain {needed!r} ({why})")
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
    marks = sorted({m.group(0) for m in KEYWORD_TRADEMARKS.finditer(t)})
    if marks:
        problems.append(f"keywords.txt: Apple trademarks {', '.join(map(repr, marks))} belong in the description")
    return problems


def shared_subtitle_problems() -> list[str]:
    """The name and subtitle are shared with the Mac listing, so they must be true of the phone too."""
    problems = []
    meta = REPO / "engine" / "appstore" / "metadata" / "en-US"
    for file in ("name.txt", "subtitle.txt"):
        p = meta / file
        if not p.is_file():
            problems.append(f"{p.relative_to(REPO)}: missing (is the engine submodule checked out?)")
            continue
        t = text(p)
        if not t or len(t) > 30:
            problems.append(f"the shared {file} {t!r} must be 1 to 30 characters")
        for q in check_text(file, t):
            problems.append(f"the shared {q} ({p.relative_to(REPO)}; change it in the desktop repo and App Store Connect)")
    name = meta / "name.txt"
    if name.is_file() and text(name) != APP_NAME:
        problems.append(f"the shared name.txt is {text(name)!r}, not {APP_NAME!r}")
    return problems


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
    ap.add_argument("--release", action="store_true", help="also fail on the shared name and subtitle")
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
    for sub in shared_subtitle_problems():
        if args.release:
            problems.append(sub)
        else:
            print(f"warning: {sub}", file=sys.stderr)
    for p in problems:
        print(f"error: {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
