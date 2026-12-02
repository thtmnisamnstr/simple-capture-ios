## ADR-XXX: Editor preview layer calls go through the EngineClient actor in a serial chain

- **Status:** Draft (layer-2 editor stream, 2026-12-01)
- **Context:** `attach_layer` blocks until the render thread has made the surface (up to 5 s) and
  `detach_layer` until it has dropped it (docs/FFI.md). D.5 lists only `seek`, `resize` and
  `set_active` as main-thread safe. `EngineClient` (Bridge, not owned by this stream) exposes no
  layer methods, and `MetalLayerView` reports attach, resize and detach from UIKit layout, which
  can happen before the session is open and in quick succession (a size change right after the
  first attach).
- **Evidence:** `rust/sc-mobile/src/editor.rs` `editor_attach_layer` waits on the render thread;
  `editor_resize` only updates a pending request, so a resize that reaches Rust before the attach
  it follows is lost. `MetalLayerView.detach()` is called from `didMoveToWindow(nil)` and from
  `dismantleUIView`, after which UIKit may release the view.
- **Decision:** An `extension EngineClient` in `Editor/EditorEngine.swift` adds
  `attachLayer(_:layer:widthPx:heightPx:)` and `detachLayer(_:)`, taking the session handle
  `openEditor` returned, so the blocking calls run on the actor like every other FFI call.
  `EditorModel` runs attach, resize and detach one after another in a single task chain, holding
  the `MetalLayerView` (and so its layer) in a keep-alive box until the call that uses it has
  returned. A layout before the session is open is remembered; the model re-attaches once the
  session is ready. `close()` waits for the chain, then closes the session.
- **Alternatives:** Calling `attachLayer` on the main thread (blocks the UI up to 5 s);
  detaching synchronously on the main thread (not listed as main-thread safe); editing
  `EngineClient` (owned by another stream; the integrator may move these two methods there).
- **Consequences:** The preview appears only after the session is open. On the simulator the
  first frame also waits for Metal shader compilation (about 20–30 s on a cold simulator), so
  screenshots wait 25 s; a device does not.

## ADR-XXX: Editor re-attach notification and launch route

- **Status:** Draft (layer-2 editor stream, 2026-12-02)
- **Context:** D.6 says the app-wide handler calls `setActive(true)`, `audioReset()` and
  re-attaches the preview on becoming active. The handler and the `-scScreen editor` route belong
  to the library (app shell) stream and are not in this worktree. The library stream's worktree
  defines `Notification.Name.scReattachPreview` = `"sc.reattachPreview"` in
  `Common/AppNotifications.swift`, posted by `AppLifecycle.didBecomeActive()` right after
  `setActive(true)`, and routes `-scScreen editor` to the newest project after `-scDemo 1` made
  the demo.
- **Evidence:** `.worktrees/library/app/Sources/Common/AppNotifications.swift`,
  `.worktrees/library/app/Sources/App/AppLifecycle.swift`, `AppModel.route(to:)` there.
- **Decision:** The editor observes `Notification.Name.editorReattachPreview`, declared in
  `Editor/EditorEngine.swift` with the same string `"sc.reattachPreview"`, so it works with the
  library's poster after the merge without a duplicate symbol; it then calls
  `MetalLayerView.reattach()`, which attaches again at the current size. The editor does not
  observe `UIApplication.didBecomeActiveNotification` itself, because an attach that reaches Rust
  before `setActive(true)` waits 5 s on the parked render thread. It does observe
  `UIApplication.didReceiveMemoryWarningNotification` to drop its own thumbnail cache (D.6 "drop
  Swift image caches"); the engine call is the app's. `EditorLaunchRoute(app:)` (debug only)
  stands in for the library's route while this stream is tested alone: it makes the demo
  project with `debug_make_demo` when `-scDemo 1` is given, otherwise opens the newest project.
  It is unused once the library's router is merged and may be deleted then. The UI tests also
  pass `-scFresh 1` (the library's "start with no projects" argument) so they start from a new
  demo after the merge too.
- **Alternatives:** Re-attaching from `scenePhase` inside the editor (ordering against the
  app-wide `setActive(true)` is not guaranteed); defining `scReattachPreview` here (two
  definitions of one symbol would not compile after the merge).
- **Consequences:** Until the merge the branch's `RootView` is the library stub, so
  `-scScreen editor` and the re-attach only work with the integrator's wiring (or the local test
  harness this stream used, described in its report).

## ADR-XXX: Touch range selection with Mark In / Mark Out; tool panels as one view each

- **Status:** Draft (layer-2 editor stream, 2026-12-01)
- **Context:** The desktop selects a timeline range with Shift-drag or the I and O keys. The
  timeline view (`Editor/Timeline`) has no range gesture; a plain drag already scrolls, scrubs or
  trims. M3.3 needs range delete; later streams need a place for their panels.
- **Evidence:** `engine/ui/src/routes/Editor.svelte` `case 'i'` / `case 'o'`; `TimelineView`
  gestures.
- **Decision:** The tool strip has Mark In and Mark Out buttons that set the range exactly as the
  desktop's I and O keys (`EditorEdits.markIn/markOut`), and Clear Range. Delete, Cut and Copy act
  on a non-empty range first, then on the selected clips, as on the desktop. Each tool panel is
  one SwiftUI view in `Editor/Panels/<Tool>Panel.swift` taking only `model: EditorModel`;
  `EditorPanel` switches on `EditorTool`. Compact width shows it in a sheet with detents
  `[.height(300), .medium, .large]` and background interaction up to medium; regular width shows
  the same view in the inspector column. Speed opens the Clip panel (speed and mute, the
  desktop inspector's Clip tab); Mute toggles directly from the strip.
- **Alternatives:** A two-finger drag for ranges (conflicts with pinch zoom); a single shared
  panels file (every later stream would edit it).
- **Consequences:** Later streams replace only their own panel file. Single-key and Command
  shortcuts other than ⌘E are left to M8.2, because a text field in the inspector would otherwise
  lose Space, ⌘Z and ⌘C to the editor.
