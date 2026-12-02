## ADR-XXX: `editor-frame` coordinates are drawable pixels on the phone

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (`attach_layer`) and D.4 (`editor_render.rs` keeps the `editor-frame` JSON).
- **Context:** The desktop reports `editor-frame` rectangles and text quads in page points, dividing pixels by the window's scale factor, and places the canvas inside a `rect` the page sends with the `rect` action. G.2 removes `rect` and gives `attach_layer(layer, width_px, height_px)` no scale factor.
- **Evidence:** engine/app/src/editor_render.rs divides by `scale` from `StagePage`; the G.2 signature carries only pixel sizes.
- **Decision:** On the phone the whole attached layer is the preview: the canvas is the largest even-sized rectangle of the project's shape inside the drawable, centred, and every `editor-frame` coordinate is in drawable pixels (scale 1). The JSON keys and shapes are the desktop's. Swift divides by the layer's `contentsScale` to place overlays.
- **Alternatives:** Adding a scale argument to `attach_layer` (changes the frozen G.2 signature); reading `contentsScale` from the layer in Rust (needs objc2 in `sc-mobile`, a new direct dependency).
- **Consequences:** The Swift mirror of `EditorFrame` is unchanged; only the unit differs, and FFI.md says so.
