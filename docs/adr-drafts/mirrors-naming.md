## ADR-XXX: Swift JSON mirrors use the JSON key names, Int for counts, Int64 for times

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 and M1.3.
- **Context:** G.4 asks for Codable structs ported one-to-one from the TypeScript mirrors in
  `engine/ui/src/lib/{editor,text,types,exporting,appinfo}.ts`, but does not say how Swift names
  map to JSON keys, how wide non-time integers are, or what to call types whose TypeScript or Rust
  names clash with Swift or SwiftUI.
- **Evidence:** `.swift-format` turns `AlwaysUseLowerCamelCase` off. A `JSONDecoder` key strategy
  (`convertFromSnakeCase`) loses information on keys such as `size_1080` or `width_px_1080`, and it
  would also apply to the unknown keys a mirror keeps. SwiftUI declares `Canvas` and `Edge`, and
  Swift declares `Encoder`.
- **Decision:** Stored properties use the JSON key exactly (`start_tl_ns`, `corner_radius`), so the
  TypeScript mirrors stay the naming reference and no key strategy is used. There are two keyword
  exceptions: `TextAnim.in_` (JSON `in`) and `GifSettings.repeat_` (JSON `repeat`). Enum cases are
  lowerCamelCase with the JSON string as the raw value (`.rect16x9 = "rect_16_9"`,
  `.r9x16 = "9:16"`). Every `*_ns` field and every other i64 time is `Int64`. Other integers
  (u32, i32, u16, u8, u64 counts and sizes) are `Int`. f64 is `Double`. Renamed types:
  sc_core `Canvas` becomes `ProjectCanvas` (the TypeScript name), `Edge` becomes `TrimEdge`,
  sc_export `Encoder` becomes `ExportEncoder`, `Format` becomes `ExportFormat`, project `Track`
  becomes `RecordingTrack` (`Track` is the edit model's screen/camera), the export DTOs become
  `ExportStateDto` and `ExportProgressDto`, and `LibraryItem` is a typealias of
  `ProjectSummary`. Every mirror type is declared `nonisolated` because the app target defaults
  to MainActor isolation and events are decoded on Rust threads.
- **Alternatives:** camelCase properties with explicit CodingKeys raw values (more code, and the
  names no longer match the TypeScript, which other streams read as the reference);
  `convertFromSnakeCase` (lossy, see Evidence); `UInt32` for u32 fields (exact, but awkward in UI
  arithmetic, and Rust rejects out-of-range values anyway).
- **Consequences:** Swift code that touches these types reads like the TypeScript. Negative or
  over-wide values in `Int` fields would be rejected by Rust when sent back. Today only `Speed`,
  `layer`, `weight`, `fps` and the GIF numbers are sent back.
