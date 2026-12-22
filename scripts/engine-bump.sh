#!/bin/bash
# just engine-bump SHA (docs/PLAN.md D.3): move engine/ to SHA on desktop main or, until 0.2.0 is on
# main, release/0.2 (ADR-088), reseed the lock
# file, check it, and print the session-layer diff that must be ported.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
SHA="$1"
git -C engine fetch -q origin
git -C engine merge-base --is-ancestor "$SHA" origin/main ||
    git -C engine merge-base --is-ancestor "$SHA" origin/release/0.2 ||
    { echo "engine-bump: $SHA is not on desktop origin/main or origin/release/0.2" >&2; exit 1; }
OLD=$(git -C engine rev-parse HEAD)
git -C engine checkout -q "$SHA"
cp engine/Cargo.lock rust/Cargo.lock
(cd rust && cargo metadata --format-version 1 >/dev/null)
scripts/check-lock.sh
echo "engine-bump: $OLD -> $(git -C engine rev-parse HEAD). Port every change below into sc-mobile and the Swift mirrors, then update docs/PORTED_FROM.md:"
git -C engine diff --stat "$OLD..$SHA" -- app/src/editor.rs app/src/editor_render.rs app/src/editor_media.rs app/src/library.rs app/src/exports.rs app/src/dto.rs ui/src/lib
git -C engine diff "$OLD..$SHA" -- app/src/editor.rs app/src/editor_render.rs app/src/editor_media.rs app/src/library.rs app/src/exports.rs app/src/dto.rs ui/src/lib
