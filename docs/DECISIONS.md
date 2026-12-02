# Decisions

ADRs for this repo, in the desktop repo's format (`## ADR-NNN: Title`, then bold-label bullets Status,
Context, Evidence, Decision, Alternatives, Consequences). Each names the docs/PLAN.md section it
replaces or fills in.

## ADR-001: Provisional engine pin while desktop PRs are in CI

- **Status:** Accepted (2026-12-01). Fills in docs/PLAN.md M0.2 and D.3.
- **Context:** The owner asked for an unattended build without stopping at ★ gates. M0.2 pins
  the engine to "Engine pin for iOS M0", which only exists after D1 merges and Gate D1 passes.
  Desktop CI takes about 40 minutes per run.
- **Decision:** While D1's pull requests (desktop #7 to #10) are in CI, `engine/` is pinned to
  the D1.3 branch tip. `scripts/check-engine.sh` fails on a pin that is not on desktop `main`
  unless `SC_ALLOW_PROVISIONAL_PIN=1`; `just doctor` warns. As soon as D1.3 merges, the pin
  moves to the merge SHA with `just engine-bump`.
- **Consequences:** Until then `just check` needs `SC_ALLOW_PROVISIONAL_PIN=1`, and STATUS says so.

## ADR-002: Lock-file check compares within semver ranges

- **Status:** Accepted (2026-12-01). Refines docs/PLAN.md D.3 step 3 (`scripts/check-lock.sh`).
- **Context:** UniFFI 0.33.0 needs `cargo_metadata` 0.23 and `cargo-platform` 0.3; the engine
  lock has 0.19 and 0.1 of those for its own build tools. These are semver-incompatible
  additions, not drift. Seeding with `cargo metadata` also moved `target-lexicon` from 0.13.5 to
  0.13.6, which is drift.
- **Decision:** `check-lock.sh` fails when a crate in both lock files has a version in
  `rust/Cargo.lock` that the engine lacks but the engine has a version in the same semver range
  (lock drift); it prints a note for a semver-incompatible extra version. Drift is undone with
  `cargo update -p <crate>@<new> --precise <engine version>` (done once for `target-lexicon`),
  never with a plain `cargo update`.

## ADR-003: UniFFI module map for a static-library xcframework

- **Status:** Accepted (2026-12-01). Fills in docs/PLAN.md D.3 (`just rust`).
- **Context:** `uniffi-bindgen-swift --xcframework` writes `framework module sc_mobileFFI`,
  which only works for an xcframework of frameworks. Ours holds a static library plus headers.
- **Decision:** `build-rust.sh` generates the module map without `--xcframework`
  (`module sc_mobileFFI`), with `--metadata-no-deps`, reading the metadata straight from the
  simulator `libsc_mobile.a`.

## ADR-004: UniFFI's MPL-2.0 licence and where deny.toml lives

- **Status:** Accepted (2026-12-01). Fills in docs/PLAN.md M0.5.
- **Context:** `deny.toml` is copied from the engine (targets changed to the three Apple
  targets). UniFFI and its eight sub-crates are MPL-2.0, which the engine's allow-list only
  permits per crate (as it does for Tauri's MPL dependencies, ADR-004 of the desktop repo).
- **Decision:** Allow MPL-2.0 for exactly `uniffi`, `uniffi_bindgen`, `uniffi_core`,
  `uniffi_internal_macros`, `uniffi_macros`, `uniffi_meta`, `uniffi_parse_rs`,
  `uniffi_pipeline` and `uniffi_udl`, used unmodified (file-level copyleft). The file lives at
  `rust/deny.toml` because cargo-deny runs from the Rust workspace (`just deny`).
- **Consequences:** The licences list in Settings → About (M8.5) names UniFFI under MPL-2.0.
