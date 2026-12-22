#!/bin/bash
# The engine submodule must be clean and its commit must be on desktop main (docs/PLAN.md D.3), or
# on release/0.2 until 0.2.0 is on main (ADR-088).
# SC_ALLOW_PROVISIONAL_PIN=1 downgrades the "not on main" failure to a warning while a desktop PR
# is still in CI (recorded in docs/STATUS.md).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
D=$(git -C engine status --porcelain)
[ -z "$D" ] || { echo "check-engine: engine/ has local changes:"; echo "$D"; exit 1; }
if git -C engine merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
  echo "check-engine: ok ($(git -C engine rev-parse --short HEAD) is on desktop main)"
elif git -C engine merge-base --is-ancestor HEAD origin/release/0.2 2>/dev/null; then
  echo "check-engine: ok ($(git -C engine rev-parse --short HEAD) is on desktop release/0.2)"
elif [ "${SC_ALLOW_PROVISIONAL_PIN:-0}" = 1 ]; then
  echo "check-engine: WARN $(git -C engine rev-parse --short HEAD) is not on desktop main (provisional pin allowed)"
else
  echo "check-engine: FAIL $(git -C engine rev-parse --short HEAD) is not on desktop main or release/0.2"; exit 1
fi
