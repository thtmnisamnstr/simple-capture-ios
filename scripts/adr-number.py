#!/usr/bin/env python3
"""Moves docs/adr-drafts/*.md into docs/DECISIONS.md with the next free ADR numbers."""
import pathlib, re, sys
root = pathlib.Path(__file__).resolve().parent.parent
dec = root / "docs/DECISIONS.md"
drafts = sorted((root / "docs/adr-drafts").glob("*.md"))
text = dec.read_text()
nums = [int(n) for n in re.findall(r"^## ADR-(\d+):", text, re.M)]
n = max(nums, default=0)
for d in drafts:
    body = d.read_text().strip()
    parts = re.split(r"(?m)^(?=## ADR-)", body)
    for p in parts:
        if not p.strip():
            continue
        n += 1
        p = re.sub(r"^## ADR-[^:]*:", f"## ADR-{n:03d}:", p.strip(), count=1)
        if not p.startswith("## ADR-"):
            p = f"## ADR-{n:03d}: {d.stem}\n\n" + p
        text = text.rstrip() + "\n\n" + p + "\n"
        print(f"ADR-{n:03d} <- {d.name}")
    d.unlink()
dec.write_text(text)
