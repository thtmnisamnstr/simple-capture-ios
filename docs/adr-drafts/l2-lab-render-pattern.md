## ADR-XXX: The Lab's Render item draws its own 60 fps pattern instead of playing the demo

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md M0.8 (Spike S5, Lab item "Render").
- **Context:** M0.8 asks for "an animated test pattern at 60 fps through the engine's compositor
  into the Metal view of G.2" and the layer-2 brief passes at 55 fps or more for 5 s. The
  suggested simplest path was to open the demo project in an `EditorSession`, attach the layer
  and play.
- **Evidence:** The demo project (`debug_make_demo`, `rust/sc-mobile/src/engine.rs`) is 30 fps
  (`demo::FPS = 30`) and the editor's render loop (`editor_render.rs`) draws a new frame only when
  the shown frame index `tl * fps / 1e9` changes, so playing it presents at most 30 frames a
  second. Counting `frames_presented` or `editor-frame` events on that path can never reach 55
  and the item would fail on every device.
- **Decision:** `rust/sc-mobile/src/lab.rs` exports a `LabRender` object with its own render
  thread and its own `Compositor` (`Backend::Auto`). It opens the same native `Sink` on the
  `CAMetalLayer` that the editor uses and composites, every frame, an NV12 1280×720 screen layer
  generated for that frame (a bar sweeping once a second and a flashing top band) plus an RGBA
  square moved by an affine map, over a canvas-sized background, paced to at most 60 frames a
  second (the surface is Fifo, so a 60 Hz display paces it too). `set_active(false)` returns once
  the thread is parked; `detach` returns once the surface is dropped. The Lab measures five
  one-second windows (PASS when the slowest is at least 55 fps), then parks the renderer exactly
  as the resign-active path does, checks that no frame is presented for a second while parked
  and that frames resume after `set_active(true)`. The Lab screen forwards
  `willResignActive`/`didBecomeActive` to the renderer, keeps the pattern on screen after a
  single Render run so the owner can rotate the device and leave and return, and counts those
  cycles. The UI test backgrounds and foregrounds the app ten times and checks that the counter
  still advances.
- **Alternatives:** Playing the demo through the editor session (capped at 30 fps, see Evidence);
  lowering the threshold to the project's frame rate (C.2 forbids weakening a check); adding an
  `fps` argument to `debug_make_demo` (engine.rs belongs to another stream, and a 60 fps demo would
  measure decoding as much as presenting).
- **Consequences:** The Render item proves the compositor and the Metal surface at 60 fps and the
  park/resume gate; decoding speed is proven separately by the Decode item. The renderer uses a
  second GPU device while it runs; the Lab hides the pattern before the next item when running
  all items.
