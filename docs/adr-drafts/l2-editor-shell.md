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

- **Status:** Draft (layer-2 editor stream, 2026-12-01)
- **Context:** D.6 says the app-wide handler calls `setActive(true)`, `audioReset()` and
  re-attaches the preview on becoming active. The handler belongs to the library/root stream and
  was not in this worktree; neither was the `-scScreen editor` route.
- **Evidence:** `app/Sources/App/RootView.swift` is a stub showing `LibraryScreen`; no
  `Notification.Name` existed in `app/Sources`.
- **Decision:** `Notification.Name.engineDidBecomeActive`
  (`"com.simplecapture.engine-did-become-active"`) is defined in `Editor/EditorEngine.swift`. The
  app-wide handler posts it on the main thread after `setActive(true)` and `audioReset()`; the
  editor then calls `MetalLayerView.reattach()`, which attaches again at the current size. The
  editor does not observe `UIApplication.didBecomeActiveNotification` itself, because an attach
  that reaches Rust before `setActive(true)` waits 5 s on the parked render thread.
  `EditorLaunchRoute(app:)` (debug) makes the demo project with `debug_make_demo` when
  `-scDemo 1` is given, otherwise opens the newest library project, then shows `EditorScreen`.
- **Alternatives:** Re-attaching from `scenePhase` inside the editor (ordering against the
  app-wide `setActive(true)` is not guaranteed).
- **Consequences:** The integrator keeps one definition of the notification name and routes
  `-scScreen editor` to `EditorLaunchRoute`. Until then the editor does not re-attach after
  returning from the background (the engine still renders into the surface it kept).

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
