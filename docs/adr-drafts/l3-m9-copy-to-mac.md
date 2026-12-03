## ADR-XXX: Copy to Mac on the phone: provider, markers, listener and pairing details the plan leaves open

- **Status:** Accepted (2026-12-02, docs/PLAN.md M9.1-M9.4, G.5, D.6, D.8). Provisional until Gate D6;
  the engine pin used while building it is desktop `09054be` (branch `companion/d7-2-lib`, not yet on
  desktop main), so the integrator moves the real pin once desktop PRs #11, #14 and #15 merge.
- **Context:** G.5 fixes the wire protocol and `SimpleCaptureKit/SCLink` implements both ends
  (`LinkServer`, `ProjectProvider`, `LinkClient`). The plan leaves open how the phone builds the
  provider from the engine's Library, where "On your Mac" is stored, how `busy` is detected, where
  the paired Macs and the phone's `device_id` live, how pairing and the lifecycle drive the one
  listener, and how simulator tests reach the app's server.
- **Evidence:** `app/Tests/Link` (Swift Testing, simulator): provider file order and exclusions,
  persisted hash cache with change detection, states, poster JPEG, marker writes and stale-marker
  removal; Keychain attributes; an in-process `LinkClient` that pairs over 127.0.0.1 with a fixed
  secret, lists, pulls the real engine's demo project byte for byte, reports `done` (the Library's
  `on_mac` turns true), and receives `bye{background}` on resign-active. `app/UITests/LinkUITests`
  does the same through the real UI with `-scLinkLoopback`. Rust host test
  `library::tests::on_mac_follows_the_marker_and_is_left_out_when_false`.
- **Decision:**
  - **Provider (`app/Sources/Link/LibraryProjectProvider.swift`).** The list comes from the engine's
    `library` JSON (newest first), the project `id` from each folder's `project.json`, files straight
    from disk with `LinkPath.isSent`/`isValid` (no `.lock`, `thumbs/**`, dot paths or symbolic
    links), in `LinkPath.transferOrder`. `duration_ns` is the length the Library shows (edited
    length when there is one). `bytes` is the sum of the files that would be sent. `rev` in
    `list_ok` is given only when every file's hash is already cached ("null until hashed");
    `manifest` hashes what is missing.
  - **Hash cache.** `(path relative to the projects folder, size, mtime in ns)` → SHA-256, in
    `Application Support/simple-capture/link/hashes.json`. Relative paths survive the container
    move an app update causes. While Copy to Mac is on, every `library-changed` event (a take
    finalized, an import, an edit closing) triggers one background pass that hashes new files and
    prunes entries for files that are gone.
  - **States.** `recording` comes from the engine (`project.json` state). `busy` is a project open
    in the editor or Add Yourself (read from `AppRouter` through `ProjectActivity`, so the recorder
    and editor code are untouched) or any folder holding the engine's `.lock` (a take between
    begin and finish, `add_tracks`). `busy` and `recording` projects answer `not_ready`.
    Damaged and recovered projects are `ready`; the Mac's `import::land` decides.
  - **Poster.** The engine's `thumbs/poster-v1.png` (480 px wide; drawn on demand for ready
    projects) re-encoded with ImageIO as JPEG quality 0.8, scaled down if ever wider than 480 px,
    cached as `thumbs/poster-link.jpg` while newer than the PNG.
  - **"On your Mac".** `done` writes `.on-mac.json` (`{"v":1,"rev","at"}`) into the project folder.
    A dot file is never sent and moves with renames. Rust's `library` reports `on_mac: true` when it
    exists (left out when false, so the JSON fixtures are unchanged). Whenever the provider computes
    a project's `rev` and it differs from the marker's, it deletes the marker (the Mac's copy is
    older). After any marker change the service posts `library-changed` locally so the Library
    redraws. Nothing is ever deleted besides the marker.
  - **Keys and identity.** The link key: `LinkKeyStore`, Keychain generic password (service
    `com.simplecapture.link`, account `link-key`), `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
    not synchronizable, made with CryptoKit; Forget All Macs replaces it. The phone's `device_id` is
    16 random bytes in lowercase hex, made once and kept with the paired Macs' names and dates in
    `Application Support/simple-capture/link/peers.json` (no keys in it). `device_name` is
    `UIDevice.current.name` (the model name without the user-assigned-name entitlement, which is
    not requested), `model` is the hardware identifier.
  - **One listener (`LinkService`).** Runs only while Copy to Mac is on (a persisted switch, off by
    default) and the app is active; changes are serialized through one task queue. Pairing:
    scanning (VisionKit `DataScannerViewController`, QR only, codes that start with `SCPAIR1.`) or,
    in debug builds, pasting the code switches the listener to pairing mode for at most 120 s;
    `pair_done` saves the Mac (named as in the QR code) and the listener returns to normal mode.
    `willResignActive` and `didEnterBackground` say `bye{background}` (inside a UIKit background task
    so the frame leaves before suspension) and stop listening; `didBecomeActive` starts again.
    Resign-active is used, not only background, as the brief and M9.4 ask; Control Center therefore
    pauses a copy, and the Mac resumes it (G.5 landing step 6).
  - **Screen awake.** While a Mac is connected the idle timer is off; on disconnect it is turned back
    on only if Record, Add Yourself or Export (which manage it themselves) are not on screen.
  - **Status.** Ready / Waiting for <Mac> / Connected / Preparing “title” / Copying “title” /
    “title” is on your Mac / Paused / an error; a Local Network denial (`PolicyDenied`) says where
    to turn it on. Never a key or code.
  - **Screens.** Settings keeps a "Copy to Mac" row (Off / On / On, N Macs) that pushes
    `CopyToMacScreen`; `-scScreen link` presents the same screen as its own sheet (`AppRouter.Sheet.link`).
  - **Tests and debug.** `-scLinkLoopback <port>` (debug builds only) listens on 127.0.0.1 at that
    port without Bonjour, with a separate Keychain account, peers file and switch that start empty
    and off, so UI tests never touch a real pairing and never trigger the Local Network prompt.
  - **netcheck.** `import SCLink`/`SCLinkProtocol` join `Network` as imports allowed only under
    `app/Sources/Link/`; `NWBrowser`/`LinkBrowser` may not appear in `app/Tests` or `app/UITests`.
- **Alternatives:** Asking Rust for project ids and hashes (Rust would have to read every track and
  the plan keeps the link out of Rust); storing "On your Mac" in `project.json` (a shared-contract
  change and an autosave race with the editor); deriving `busy` only from `.lock` (the editor does
  not hold one on the phone); `kSecAttrAccessibleWhenUnlocked` (the listener only runs in the
  foreground anyway, but the plan names AfterFirstUnlockThisDeviceOnly); keeping the listener
  through resign-active and stopping only on background (fewer pauses, but not what D.6's M9.4
  test asks for).
- **Consequences:** The end-to-end pull is proven only against `LinkClient` over loopback; the Mac
  app (desktop D6) does not exist yet, so Bonjour discovery, the Local Network prompt, real Wi-Fi
  and USB, QR scanning with a camera and the "On your Mac" round trip with a real Mac are Gate D6
  items. The badge clears only when the provider next hashes the project (while Copy to Mac is
  on), so an edit made with Copy to Mac off keeps the badge until it is turned on again.
