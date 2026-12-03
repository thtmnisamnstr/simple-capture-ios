## ADR-XXX: Editor keyboard shortcuts are scene menu commands mirroring the desktop key handler

- **Status:** Accepted (layer 3, stream m8; replaces nothing in the plan, fills in M8.2 and the
  D.8 keyboard paragraph).
- **Context:** D.8 asks for the desktop editor's keys on an iPad keyboard (at least Space, J/K/L,
  arrows, Delete, ⌘Z, ⇧⌘Z, ⌘C, ⌘X, ⌘V, ⌘D, ⌘E, T and the split key), discoverable with the
  ⌘-hold list. SwiftUI offers `keyboardShortcut` on buttons in the view, `onKeyPress` (needs focus,
  not discoverable) and `Commands` on the scene (the iPadOS menu bar and the ⌘-hold list).
  Several keys (⌘Z, ⌘C, ⌘X, ⌘V, ⌘A) are also the system's text-editing keys.
- **Evidence:** engine/ui/src/routes/Editor.svelte `onkeydown` (the whole table, including ⇧←/⇧→
  one second, ↑/↓ previous/next cut, Home/End, N snapping, ⌘=/⌘- zoom, Esc clear, B blur box,
  ⌘A select all, and text-item ⌘C/⌘X/⌘V/⌘D); its `typing(e)` guard ignores keys while an input
  has focus. UIKit gives text input priority over plain-key commands
  (`UIKeyCommand.wantsPriorityOverSystemBehavior` defaults to false).
- **Decision:** One `EditorKey` table (app/Sources/Editor/EditorKeyboard.swift) lists every
  desktop key with its menu title; `EditorCommands` installs them on the `WindowGroup` as the
  Edit menu's Undo/Redo and Cut/Copy/Paste groups (replaced) plus "Playback" and "Timeline" menus.
  The open editor publishes an `EditorKeyTarget` with `focusedSceneValue`; it is nil while the
  Export sheet or the rename alert is up, so keys never act behind them. When a text field is
  first responder (found with a nil-targeted action) or there is no editor, ⌘Z/⇧⌘Z go to the
  responder's undo manager and ⌘X/⌘C/⌘V/⌘A are sent up the responder chain as the standard edit
  actions, exactly what the system menu would have done; the other editor keys do nothing while
  typing (as the desktop's `typing(e)`). J/K/L, frame steps, cut jumps, text paste and the Delete
  target are pure functions in `EditorKeys`, unit-tested against the desktop's rules. ⌘E moved
  from the Export button to the menu (one binding).
- **Alternatives:** `keyboardShortcut` on the visible toolbar buttons (only works while the
  button is on screen; Delete, Paste and Speed appear only with a selection, and the strip
  scrolls). Both of the following were built and measured in the simulator and dropped: a UIKit
  first-responder view with `keyCommands` (`wantsPriorityOverSystemBehavior`) and
  `pressesBegan`, and a focusable editor with `onKeyPress`. Either one makes something the first
  responder, and then the scene's replaced Cut/Copy/Paste commands stopped reaching the editor
  (⌘C did nothing); neither received an unmodified arrow, Delete, Esc, Home or End from XCUITest
  either (see Consequences).
- **Consequences:** XCUITest's `typeKey` does not deliver unmodified arrows, Delete, Esc, Home
  or End to the app at all (probed with a menu command, a first-responder `UIKeyCommand`,
  `pressesBegan` and `onKeyPress`: nothing arrived, while ⇧→ arrived through each). Those keys
  are covered by the unit tests of the key table and actions and by manual steps K2/K3 on a real
  keyboard; if on a device the system takes them before the menu, the fallback is the
  first-responder `UIKeyCommand` with priority for those keys only. Editor keys appear in the iPadOS menu bar under Edit, Playback and Timeline
  and in the ⌘-hold list. With no editor open, Cut/Copy/Paste/Select All/Undo behave as the
  system's. A future screen with its own ⌘ keys adds them to `EditorCommands` or its own
  `Commands`; the table in docs/MANUAL_TEST.md lists `EditorKey.allCases`.
