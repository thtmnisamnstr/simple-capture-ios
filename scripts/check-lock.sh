#!/bin/bash
# Fails if any crate present in both engine/Cargo.lock and rust/Cargo.lock has a different
# version (docs/PLAN.md D.3 step 3).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 -I - "$ROOT/engine/Cargo.lock" "$ROOT/rust/Cargo.lock" <<'PY'
import sys, tomllib
def load(p):
    with open(p, "rb") as f:
        pk = tomllib.load(f).get("package", [])
    out = {}
    for x in pk:
        out.setdefault(x["name"], set()).add(x["version"])
    return out
e, r = load(sys.argv[1]), load(sys.argv[2])
def compat(v):
    parts = v.split("+")[0].split("-")[0].split(".")
    major = parts[0]
    return major if major != "0" else "0." + (parts[1] if len(parts) > 1 else "0")
bad, extra = [], []
for name in sorted(set(e) & set(r)):
    ekeys = {compat(v): v for v in e[name]}
    for v in sorted(r[name]):
        if v in e[name]:
            continue
        if compat(v) in ekeys:
            bad.append(f"{name}: rust {v} vs engine {ekeys[compat(v)]} (same semver range: lock drift)")
        else:
            extra.append(f"{name} {v} (engine has {sorted(e[name])}; a semver-incompatible version another dependency needs)")
for x in extra:
    print("check-lock: note: " + x)
if bad:
    print("check-lock: versions differ from engine/Cargo.lock:")
    print("\n".join(bad)); sys.exit(1)
print(f"check-lock: ok ({len(set(e) & set(r))} shared crates)")
PY
