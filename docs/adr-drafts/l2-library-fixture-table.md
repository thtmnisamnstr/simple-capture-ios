## ADR-XXX: The Swift fixture test maps each Rust fixture file by its exact name

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 and M1.3; replaces the key scheme
  of docs/adr-drafts/mirrors-fixture-names.md, which the Rust tests did not follow.
- **Context:** The Rust tests (`json_fixtures.rs`, `assemble_contract.rs`) write 96 fixtures under
  the names docs/FFI.md and docs/FFI_RECORDING.md list (`app-library-item.json`,
  `event-export-state-failed.json`, `roundtrip-editop-split.json`, `recording_begin_spec.json`).
  The earlier Swift table keyed fixtures by `<key>[.<variant>]` and by Rust type name, so 81 of
  them had no entry, and it still required the deleted `_placeholder.json`.
- **Evidence:** `ls rust/sc-mobile/tests/fixtures | wc -l` is 96; before this change the fixture
  suite reported 82 issues.
- **Decision:** `MirrorFixtureTests.table` maps every fixture file name (without `.json`) to one
  check: decode as a mirror type, decode as an event through `EngineEvent.decode` (an unknown
  event fails), `null` for actions that reply nothing, or a strict round trip (decode with unknown
  keys refused, encode, compare trees) for everything Swift sends back: `roundtrip-*`,
  `app-default-camera-key` and `editor-background-image` (both are later sent inside ops), and the
  recording specs (`recording_begin_spec`, `recording_begin_import_spec`,
  `recording_finish_result`, `add_tracks_spec`). A fixture with no entry fails, and an entry with
  no fixture fails, so the table and the folder stay equal. New mirrors for shapes that had none:
  `PosterReply {path}`, `EditorOpen {project_dir}`, `ProjectRenamed {from,to,title}`,
  `CaptionsAvailability {available}`; `editor-open` and `project-renamed` became typed
  `EngineEvent` cases. Two recording mirrors live in `app/Sources/Capture/RecordingJSON.swift`,
  which the Library stream does not own, and miss optional fields (`RecordingTrackSpec.device`,
  `AddTracksTrack.video`/`audio`). Their fixtures run under `withKnownIssue`, which fails the
  test as soon as the mirror is fixed, so the entry cannot outlive the gap.
- **Alternatives:** Prefix rules (`roundtrip-editop-*` → `EditOp`): shorter, but a new fixture
  would be checked by a guess instead of failing until someone chooses its mirror. Renaming the
  Rust fixtures to the old key scheme: churn in Rust and docs for no gain.
- **Consequences:** Adding a fixture in Rust means adding one line here in the same change. The
  check was proven once: removing `border` from `CameraKey`'s coding keys failed
  `roundtrip-camera-key`, `roundtrip-editop-set-camera-key` and
  `roundtrip-editop-set-camera-static`.
