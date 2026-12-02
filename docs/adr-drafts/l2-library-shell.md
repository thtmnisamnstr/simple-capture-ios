## ADR-XXX: App shell navigation, launch router and debug launch arguments

- **Status:** Proposed (2026-12-02). Fills in docs/PLAN.md D.3 (launch-argument router), D.8
  (Library row) and M1.4 where they are silent.
- **Context:** D.8 names the screens and how each is presented but not who owns the navigation
  state; the screens have fixed initializers (`LibraryScreen(app:)`, `RecordScreen(app:onDone:)`,
  …) written by six parallel streams. D.3 lists `-scScreen link`, but there is no Link screen
  before M9. M1.4's UI test must rename and delete the demo, and a UI test cannot uninstall the
  app between runs, so leftovers from earlier runs change what the Library shows.
- **Evidence:** app/Sources/App/{AppRouter,RootView,AppModel}.swift; app/UITests/LibraryUITests.swift;
  engine/app/src/core.rs `after_recording`.
- **Decision:**
  - One `@Observable AppRouter` on `AppModel` (`app.router`) holds the `NavigationStack` path
    (`.editor(projectDir:)`), at most one sheet (Import, Export, Settings, Lab) and at most one
    full-screen cover (Record, Add Yourself). Opening one presentation closes the other, because
    SwiftUI shows one at a time. Any screen can call `app.router.openEditor(dir)`,
    `present(.export(projectDir:))` and so on; `RootView` renders the state.
  - When Record, Import or Add Yourself finish with a project (`onDone(projectDir)`), the cover or
    sheet closes and the editor opens on that project, as the desktop does after a recording
    (`after_recording` in engine/app/src/core.rs opens the editor by default). `onDone(nil)`
    (cancelled, discarded) only closes it and returns to where the user was.
  - Sheets: Import and Export use the medium and large detents, Settings the large one; all three
    use `.presentationSizing(.form)` so they are form sheets on iPad. Lab (debug builds) uses the
    large detent.
  - `-scScreen link` opens Settings, where D.8 puts "Copy to Mac", until M9 adds its own screen.
    `-scScreen editor|export` open the newest project that is not still recording, after the demo
    is made when `-scDemo 1` is also given; with no project they stay on the Library.
  - `-scDemo 1` calls `debug_make_demo` with `{"title":"Demo"}` once, on the `EngineClient`
    actor, unless a project titled "Demo" already exists. The default demo has no camera track,
    so Add Yourself can be tried on it.
  - New debug-only argument `-scFresh 1`: deletes every `.sc` folder in the projects folder before
    the engine starts, so each UI test starts from an empty Library.
  - The startup error (`AppModel.startupError`) replaces the whole UI with a
    `ContentUnavailableView` that shows the engine's message.
  - `-scTextSize` is applied only when given; before, the app pinned every other launch to the
    `.large` text size, which ignored the user's Dynamic Type setting.
- **Alternatives:** Navigation state inside `RootView` with closures passed down (every fixed
  initializer would need new parameters); `NavigationSplitView` on iPad (D.8 keeps one stack and
  changes only the grid); deleting projects through the engine in UI tests (needs the app running
  first, and races the demo).
- **Consequences:** Other streams present screens through `app.router` rather than their own
  `.sheet` on the Library. `-scFresh 1` destroys data and exists only in debug builds.

## ADR-XXX: Library layout, posters and wording on the phone

- **Status:** Proposed (2026-12-02). Fills in docs/PLAN.md D.8 (Library) and D.6 (memory warning).
- **Context:** D.8 asks for a two-column grid on compact width with title, length, date and the
  badges "Recovered" and "On your Mac", a long-press menu and a delete confirmation. It is silent
  on the poster shape, what happens at accessibility text sizes, how "On your Mac" is known
  before M9, and the wording; the desktop Library (engine/ui/src/routes/Library.svelte) is the
  reference.
- **Evidence:** desktop `.poster { aspect-ratio: 16 / 10; object-fit: contain }`, `whenLabel`,
  `formatElapsed`, the "Recording"/"Recovered"/"Damaged" state labels and the "Move to Trash"
  dialog; docs/FFI.md (`library_trash` deletes for good, `poster` fails while inactive).
- **Decision:**
  - Grid: two flexible columns at compact width, one column at accessibility text sizes (two
    columns of 170 pt cannot hold a title at the largest size without clipping), adaptive columns
    of at least 220 pt (320 pt at accessibility sizes) at regular width. Posters are 16:10, the
    picture fitted on black, the length in a capsule in the corner, as on the desktop.
  - Badges sit under the title as capsules with a symbol and a word: "Recording", "Recovered",
    "Damaged" (the desktop's states) and "On your Mac". "On your Mac" reads an optional `on_mac`
    key of the library item; nothing writes it before M9, so it is hidden until then. M9 must
    emit the key under that name (or change this mirror field).
  - Dates use the desktop's "Today 10:00" / "Yesterday 10:00" / "Dec 1, 2026 10:00"; lengths use
    `formatElapsed` (`0:06`, `1:02:03`). VoiceOver reads "title, 6 seconds, date, badges".
  - Contrast and targets (checked by `performAccessibilityAudit`): the app's red accent is under
    4.5:1 on white for body text, so Import is an outlined capsule with primary-colour text
    beside the filled red Record button (white semibold title3 text, large text, 3:1), and the
    date line uses the label colour at 72 % rather than `.secondary`. Settings and Lab are
    framed 44 pt images in the toolbar; on iOS 26 the toolbar reports a 36 pt high content
    frame inside a 44 pt glass platter, so the UI test proves the 44 pt target by tapping 3 pt
    outside that frame.
  - Each card is a plain-style `Button` with the context menu, not a tap gesture: with a tap
    gesture the end of a long press could also open the editor under the menu.
  - Long-press menu: Edit, Export, Rename, Add Yourself, Delete. All but Delete's confirmation
    are disabled while a take is being written; Add Yourself is disabled when the project already
    has a camera track or is damaged (the `add_tracks` preconditions). The same actions are
    VoiceOver custom actions.
  - Rename: an alert with a text field ("Rename Recording"), trimmed, at most 100 characters (the
    desktop field's limit); an empty or unchanged name does nothing.
  - Delete: a confirmation dialog "Delete “title”?" with "Its recording and edits are deleted
    from this device. This can’t be undone. Videos you exported are kept." The phone has no
    Trash, so the desktop's "Move to Trash" wording would be untrue.
  - Posters: `app("poster")` gives the PNG path; Swift decodes it off the main actor
    (`preparingForDisplay`) and keeps it in an `NSCache` keyed by folder, `modified_s`, state and
    length. While the app is inactive the engine refuses to render, and the earlier
    `thumbs/poster-v1.png` is used if it exists. The cache empties on `.scDropImageCaches`.
  - The list reloads on `library-changed` and `project-renamed`, every time the screen appears
    (returning from the editor), on pull to refresh, and after each action.
- **Alternatives:** Badges over the poster (they cover the picture and clip at large sizes);
  square posters (most canvases are 16:9 or 9:16, and the desktop uses 16:10); an action sheet
  for rename (no text field).
- **Consequences:** M9 owns writing `on_mac`. Engine error text (`ScError.Message`) is shown as
  is; `EngineErrorText.of` unwraps it, because UniFFI's `errorDescription` is a debug dump.

## ADR-XXX: Scene lifecycle through UIKit notifications, audio session in one coordinator

- **Status:** Proposed (2026-12-02). Fills in docs/PLAN.md D.6 and trap 18.
- **Context:** D.6 requires `set_active(false)` to return before the scene finishes resigning
  active, `set_active(true)` + `audio_reset()` + a re-attach when it becomes active,
  `memory_warning()` plus dropping Swift caches on a memory warning, and `audio_reset()` after
  an interruption or route change; only Swift touches `AVAudioSession`, and the recorder needs
  `.playAndRecord` while recording.
- **Evidence:** SwiftUI's `scenePhase` changes arrive through a later view update, while
  `UIApplication.willResignActiveNotification` is posted synchronously on the main thread before
  the app resigns; the app declares one scene (`UIApplicationSupportsMultipleScenes` false).
  docs/FFI.md says `set_active` is main-thread safe.
- **Decision:** `AppLifecycle` (App/) observes the three UIApplication notifications with
  `queue: nil`, so `set_active(false)` runs synchronously inside will-resign-active. Became active:
  `set_active(true)`, `audio_reset()` (on the `EngineClient` actor), then
  `Notification.Name.scReattachPreview`, which preview owners use to re-attach or resize their
  `MetalLayerView`. Memory warning: `memory_warning()`, then `.scDropImageCaches`.
  `AudioSessionCoordinator.shared` (Common/) sets `.playback` / `.default` at launch without
  activating the session (opening the app never stops other audio), resets audio on interruption
  end, route changes (except category changes it made itself) and media-services reset, and
  offers `beginRecording()` (`.playAndRecord`, `.videoRecording`, speaker and Bluetooth A2DP) and
  `endRecording()` for the recorder and Add Yourself, plus `headphonesConnected`.
- **Alternatives:** `scenePhase` (asynchronous, too late for trap 16); each stream configuring
  `AVAudioSession` itself (the categories would fight).
- **Consequences:** The Record and Add Yourself streams call `beginRecording()`/`endRecording()`
  instead of setting the category. Background handling (finalize a take, pause export, stop the
  link) stays in those streams, which observe `didEnterBackgroundNotification` themselves.
