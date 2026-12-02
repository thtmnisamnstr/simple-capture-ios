## ADR-XXX: Unknown keys survive in an `extra` bag; round-trip tests decode strictly

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 and trap 14.
- **Context:** Rust structs in `sc_core::project` flatten unknown keys into `extra`, so a newer
  field survives a rewrite. A Swift mirror that drops unknown keys would erase that field when it
  sends a value back inside an `EditOp` (`upsert_text`, `set_canvas`, `set_camera_key`, …). G.4
  also needs a missing Swift field to fail the round-trip test, but a bag that silently keeps the
  field would hide it.
- **Evidence:** engine/crates/core/src/project.rs (every struct has `#[serde(flatten)] extra`,
  except `Speed`); engine/crates/export/src/settings.rs (`ExportSettings` and `GifSettings` are
  `#[serde(default)]` with no `extra`, so Rust drops unknown keys there too).
- **Decision:** Each mirror of a Rust struct with `extra` has `var extra: JSONObject = [:]` and a
  hand-written `init(from:)`/`encode(to:)`. These read the named keys, put every other key in
  `extra` (through `JSONExtra`) and write it back beside the named keys. The keys the plan stores
  in `extra` are explicit optional fields: `TextItem.caption`, `Output.captions`,
  `Recording.ios` and `ProjectV1.imported_from`. Decoding with
  `EngineJSON.decoder(strict: true)` makes `JSONExtra` throw on any unknown key, and every
  round-trip check (hand samples now, Rust fixtures later) decodes strictly. A forgotten field
  therefore fails with "TextStyle has no Swift field for [letter_spacing]". On types without
  `extra` (`ExportSettings`, `Speed`, the tagged enums) a forgotten field fails the tree
  comparison instead. Both cases were proved by deleting a field. `ProjectV1` and its recording
  types are read-only mirrors with synthesized `Codable`: they ignore unknown keys, because Swift
  never writes `project.json`.
- **Alternatives:** dropping unknown keys (breaks trap 14); keeping the raw JSON beside each value
  and patching it (more code, and it cannot express edits to named fields); macros (need a Swift
  package, which C.3 forbids).
- **Consequences:** Adding a field to a Rust struct with `extra` makes the strict round-trip test
  fail until the Swift mirror names it. The app keeps working in the meantime, because the value
  rides in `extra`.
