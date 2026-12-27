# simple-capture for iPhone and iPad

A screen and camera recorder and light video editor for iPhone and iPad. Record the screen
(whole or a selection, with a camera bubble), yourself with the back and front cameras at once and
in as many clips as you like, or both; import any video; cut it down, add text, captions, music, a
voice that reads what you type, stickers, filters, a green screen and more; and export MP4, MOV or
GIF to Photos or Files, with shortcuts for TikTok, Instagram Reels, YouTube Shorts and YouTube.
Projects and videos move between your iPhones, iPads and Macs with AirDrop or a paired local link,
and Handoff continues an open project on another device.

## How it relates to the Mac app

This is the phone and tablet companion of [simple-capture](https://github.com/thtmnisamnstr/simple-capture),
the screen recorder and editor for macOS, Windows and Linux. The desktop repository is the
`engine/` git submodule here, pinned to a commit on its `main`: the Rust crates that model,
render and export a project are compiled for iOS and called through a small FFI crate
(`rust/sc-mobile`, UniFFI), and the SwiftUI app around them is in `app/`. A project made on the
phone is an ordinary simple-capture project folder, so it opens in the Mac app unchanged. Both
apps share one App Store record (bundle ID `com.simplecapture.desktop`).

## Build

You need a Mac with Apple silicon, Xcode 27 or later with an iOS simulator runtime, `just`,
`xcodegen`, `cmake`, `ninja` and the Rust toolchain from `rust/rust-toolchain.toml` (rustup installs it).

```bash
git clone --recurse-submodules https://github.com/thtmnisamnstr/simple-capture-ios.git
cd simple-capture-ios
just doctor     # checks the toolchain, creates the sc-iphone simulator, prints the fix for anything missing
just build      # Rust for the simulator, the Xcode project (app/project.yml), the app
just test-rust  # Rust host tests
just test-sim   # unit and UI tests on the simulator, headless
just check      # everything above plus lint, licences and the network check: the merge bar
just device     # build, install and launch on a connected iPhone or iPad (automatic signing)
```

The first `just rust` builds Skia and the library for text to speech (ONNX Runtime) from source and takes a
while; `scripts/voice.sh` keeps the second in `engine/third_party/out`. The Xcode project is generated
by `just gen` and never committed. `just archive` and `just export-ipa` make the App Store build
([docs/RELEASING.md](docs/RELEASING.md)); `just store-shots` makes the store screenshots.

Design and rules: [docs/PLAN.md](docs/PLAN.md), [CLAUDE.md](CLAUDE.md),
[docs/DECISIONS.md](docs/DECISIONS.md). Progress: [docs/STATUS.md](docs/STATUS.md). Hands-on test
script: [docs/MANUAL_TEST.md](docs/MANUAL_TEST.md). Changes: [CHANGELOG.md](CHANGELOG.md).

What is planned next, for this app and the desktop app, is in the desktop repository's
[ROADMAP.md](https://github.com/thtmnisamnstr/simple-capture/blob/main/docs/ROADMAP.md) (there
from desktop 0.2.0 on).

## Privacy

The app collects no data and never connects to the internet: no account, ads, analytics or
tracking. Recordings, edits and exports stay on the device unless you export or copy them
yourself, and iOS includes the app's documents in device backups. Copying a project to your own
Mac uses only your local network. The full policy is [docs/PRIVACY.md](docs/PRIVACY.md) (also in
the app under Settings > About > Privacy Policy).

## License

MIT; see [LICENSE](LICENSE). The licences of the bundled third-party software are listed in the
app under Settings > About > Licenses.
