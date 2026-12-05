# simple-capture for iPhone and iPad: agent rules

The plan is docs/PLAN.md; it is frozen. Progress goes in docs/STATUS.md; departures from the plan
get an ADR in docs/DECISIONS.md naming the plan section they replace.

Owner instruction (2026-12-01): build as fully and autonomously as possible without stopping at
★ gates or asking questions. Gates are still never marked passed by an agent: they stay "open"
in docs/STATUS.md until the owner runs them, and work past a gate is provisional.

### C.1 The working loop

1. Read Part C and Part D. Read the Part I traps for the area you are about to touch.
2. Open `docs/STATUS.md` and find the next task. Read the whole task before changing anything.
3. Make the smallest change that completes the task. Do not tidy, rename or "improve" nearby code.
4. Run every acceptance check exactly as written. Put the real output in your report. A check you
   did not run counts as failed; never write "should pass".
5. Tick the task in `docs/STATUS.md` with one line saying what was verified and how.
6. Commit with a plain-English subject in the form `Area: what changed`. iOS repo: push to `main`.
   Desktop repo: follow C.4.
7. Go to the next task, or stop if the next item is a ★ owner gate.

### C.2 When something goes wrong

- **A check fails:** fix the cause. Never weaken the check: do not delete, skip or `#[ignore]` a
  test, lower a threshold, or change an expected value to match wrong output.
- **It fails twice:** use the task's "If it fails" fallback. If the task has none, write a
  "Blocked" entry in `docs/STATUS.md` (what you tried, the exact error text, your best guess at the
  cause) and end the session. Do not invent a different architecture.
- **The plan names a file, function or line that is not there:** line numbers in this plan come
  from desktop commit `2ef208e` and are hints. Search for the symbol (`grep -rn "fn name" engine/`
  or in the desktop repo), use the real location, and note it in `docs/STATUS.md`. If the thing is
  truly gone, stop and write "Blocked".
- **The plan is silent:** choose the option closest to how the desktop app already does it, and
  record it as an ADR in `docs/DECISIONS.md` (same format as the desktop repo: `## ADR-NNN: Title`
  then bold-label bullets Status, Context, Evidence, Decision, Alternatives, Consequences) before
  writing the code that depends on it.
- **A decision in section 2 looks wrong:** do not change it. Write the evidence in
  `docs/STATUS.md` under "Questions for the owner" and carry on with other tasks.

### C.3 Never (both repos)

- Never add a dependency the plan does not name (Cargo crate, Swift package, brew formula, npm
  package, GitHub Action) without the owner's yes. Allowed additions are listed in D.9.
- Never add code that talks to the internet: no URLSession, no HTTP client crates, no analytics,
  crash reporting, remote config, update checks, or web views loading remote pages. The only
  network code is the device link (local network only) and, in its own milestone, iCloud.
- Never create or change certificates, App IDs, bundle identifiers, provisioning profiles,
  entitlements, capabilities or App Store Connect records, and never upload a build, unless the
  task says so and marks it as agent-safe. Signing and store steps belong to the owner.
- Never commit recordings, camera footage, screenshots of the owner's screen, signing files, keys,
  tokens, or `.sc` projects other than the small synthetic fixtures the plan names. Both repos are
  public.
- Never bring a window to the front or take keyboard focus. The owner keeps working while you run
  things. Do not open Simulator.app, Xcode's window, System Settings or a browser.
- Never approve, pre-approve or reset a privacy permission (no `tccutil`, no TCC database edits,
  no `simctl privacy` on anything except the simulator device this repo creates).
- Never mark a ★ gate as passed. Only the owner does that.

### C.5 iOS repo (`simple-capture-ios`) extra rules

- Never edit anything under `engine/`. It is the desktop repo as a git submodule pinned to a
  commit. Engine changes are Part E tasks done in the desktop repo; afterwards move the pin with
  `just engine-bump <sha>` (D.3).
- Never hand-edit `*.xcodeproj` or `*.pbxproj`; they are generated and git-ignored. Edit
  `app/project.yml` and run `just gen`.
- Run builds and tests through `just` recipes, which set `DEVELOPER_DIR` and the Skia build
  variables. Do not call `cargo`, `xcodebuild` or `xcrun` directly for anything a recipe covers.
- Use the simulator headless (`just sim-*` recipes) or through the Claude app's simulator panel.
  Camera, multi-camera, Photos import of real clips, the device link over USB, and performance
  cannot be proven in the simulator: those are ★ gate items, never agent claims.
- Swift: Swift 6 language mode with complete concurrency checking, SwiftUI first, UIKit only where
  the plan names it. No third-party Swift packages. Format with `just fmt` (Xcode's bundled
  `swift format`).
- Every screen works with Dynamic Type, VoiceOver labels, light and dark appearance, and any window
  size (iPad multitasking, iPhone Duo). Never set `UIRequiresFullScreen`.
- Every task that adds behaviour adds a test for it at the lowest level that can prove it: Rust
  host test, then Swift unit test, then simulator UI test.

### C.6 Shared contracts

The project folder format, the JSON shapes that cross the Rust/Swift boundary, the device-link
protocol and the caption markers are defined once, in desktop-repo code, and specified in Part G.
To change one: desktop PR first (code, tests, ADR), then `just engine-bump` in the iOS repo. Never
define a second copy of a shared type by hand where a generated or tested mirror is prescribed.

### Cross-version compatibility (owner rule, 2026-12-04)

Every iOS version must keep working with every Mac version from now on, older or newer, and the
other way round. Never break communication or integration with an older peer:
- The device-link protocol stays version 1. Only add optional keys and new messages behind a
  feature flag that both sides advertise (`hello_ok.features`); never remove or rename a field,
  change its meaning or type, or make an old request fail. Unknown values must still decode.
- A new cross-app feature is shown or enabled only when the peer advertises it; otherwise hide
  it or say "Update simple-capture on <device> to use this".
- Pairing and keys: existing pairings keep working; new key schemes fall back for older peers.
- The project format and every shared JSON shape (project.json, export.json, Handoff userInfo,
  capture.json) change additively only; unknown fields are preserved on save, and an older app
  must still open a newer project.
- Every protocol or format change adds old-peer tests (a peer without the feature, old golden
  fixtures unchanged).

### C.7 What "done" means

- A task: every acceptance check passed in this session, STATUS ticked, committed.
- A milestone: all its tasks done, `just check` green locally, CI green, the milestone's section
  of `docs/MANUAL_TEST.md` written, and the ★ gate passed by the owner.

