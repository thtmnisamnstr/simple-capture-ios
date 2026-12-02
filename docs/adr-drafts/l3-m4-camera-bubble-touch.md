## ADR-XXX: The camera bubble on a touch preview

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4.1 ("select it in
  the preview, drag to move, pinch to resize"), which does not say how the desktop's mouse
  gestures map to touch.
- **Context:** The desktop preview (engine/ui/src/routes/Editor.svelte `.cam`, `camDown`,
  `camMove`, `camWheel`) draws a dashed outline with four corner handles on the camera while
  paused; dragging the body moves it with `snapCenter` (12 CSS px), dragging a corner resizes it
  about its centre, the scroll wheel zooms the picture, and every drag edit goes out with the
  `cam-drag` coalescing key at most once per animation frame, sealed on pointer-up. Phones have
  no wheel and no hover, fingers are larger than handles, and the bubble can be 17 points wide on
  an iPhone preview.
- **Evidence:** geometry.ts and `stage::fit` are ported as `Geo` (app/Sources/Editor/Camera/
  GeoMath.swift) and pass the desktop's own tests and the shared Rust case table
  (app/Tests/Editor/GeometryTests.swift). The engine test `aDragIsOneUndoStep` shows twelve
  coalesced `set_camera_key` edits plus `seal` undo in one step.
- **Decision:** `CameraBubbleOverlay` sits over the preview (one `.overlay` line per layout in
  EditorScreen). It draws the outline where the engine drew the camera (`editor-frame` `camera`,
  divided by the layer scale), and while a finger moves it draws the dragged key locally (the
  `cameraRects` dst) so the outline follows the finger. Touch targets: 44-point squares centred
  on the corners; on a bubble smaller than 88 points the inside always moves it and the corners
  take touches just outside; the whole touch area is at least 44 points (120 when selected).
  Drag body = move with the desktop's snapping (12 points); drag corner = the desktop's corner
  maths; pinch = size × magnification, centre clamped inside; tap = select (a selected bubble has
  an accent outline and a larger pinch area; selection clears when playback starts or the timeline
  selection changes). Every gesture's edits go through `EditStream` with the `cam-drag` key
  (latest wins while one is in flight) and are sealed when the fingers lift. Camera zoom, which
  the desktop puts on the wheel, is the panel's Zoom slider. VoiceOver: the bubble is one element
  with an adjustable action (size ± 2 %) and four "Move to corner" actions.
- **Alternatives:** A full-preview gesture layer (would swallow touches meant for text and blur
  boxes from M5); pinch to zoom the camera picture instead of resizing (the plan says pinch
  resizes); sending every gesture change (floods the engine actor and the undo coalescer).
- **Consequences:** The overlay must stay the topmost camera layer when M5 adds text and blur
  overlays; it only takes touches inside the bubble's touch area. A two-finger pan is not
  supported (the desktop has none either).
