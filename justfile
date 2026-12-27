# simple-capture for iPhone and iPad. Every recipe sets DEVELOPER_DIR and runs cargo from rust/
# with --locked (docs/PLAN.md D.3).
set shell := ["bash", "-euo", "pipefail", "-c"]

export DEVELOPER_DIR := env_var_or_default("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
export SC_REQUIRE_VOICE := "1"

default:
    @just --list

# Toolchain, simulator device sc-iphone, engine submodule
doctor:
    scripts/doctor.sh

# Build libsc_mobile.a, the Swift bindings and build/ScMobile.xcframework (sim | device | all)
rust MODE="sim":
    scripts/build-rust.sh {{MODE}}

# Text to speech from the engine's pinned sources, once per platform (sim | device | all | host)
voice MODE="host":
    scripts/voice.sh {{MODE}}

# Copy the bundled fonts and voices and generate app/SimpleCapture.xcodeproj
gen:
    scripts/gen-xcode.sh

# Rust for the simulator, generate, xcodebuild build
build: (rust "sim") gen
    scripts/xcbuild.sh build

# Host tests of the Rust crate (most logic is tested here)
test-rust: voice
    cd rust && cargo test --locked -p sc-mobile

# Unit and UI tests on the sc-iphone simulator, headless
test-sim:
    scripts/xcbuild.sh test

# Unit tests only (faster)
test-unit:
    scripts/xcbuild.sh test-unit

# Boot sc-iphone headless, install and launch with launch arguments
sim-run *ARGS:
    scripts/sim.sh run {{ARGS}}

# sim-run, wait for the screen to settle, save build/shots/NAME.png
sim-shot NAME *ARGS:
    scripts/sim.sh shot {{NAME}} {{ARGS}}

fmt:
    cd rust && cargo fmt --all
    find app/Sources app/Shared app/Broadcast app/Widgets app/Tests app/UITests -name '*.swift' -not -path '*/EngineFFI/*' -print0 | xargs -0 xcrun swift-format format --in-place --configuration .swift-format

lint: voice
    cd rust && cargo fmt --all --check
    cd rust && cargo clippy --locked -p sc-mobile --all-targets -- -D warnings
    find app/Sources app/Shared app/Broadcast app/Widgets app/Tests app/UITests -name '*.swift' -not -path '*/EngineFFI/*' -print0 | xargs -0 xcrun swift-format lint --strict --configuration .swift-format

deny:
    cd rust && cargo deny check

# Networking APIs only under app/Sources/Link/
netcheck:
    scripts/netcheck.sh

# The merge bar (run locally before merging): everything, including the full UI suite
check: lint deny netcheck test-rust build test-sim
    scripts/check-engine.sh

# What GitHub CI runs (ADR-057): every unit test and a UI smoke set; hosted runners are too slow
# for the full UI suite's waits
check-ci: lint deny netcheck test-rust build
    scripts/xcbuild.sh test-unit
    scripts/xcbuild.sh test-ui -only-testing:SimpleCaptureUITests/LaunchTests -only-testing:SimpleCaptureUITests/LibraryUITests -only-testing:SimpleCaptureUITests/SettingsUITests
    scripts/check-engine.sh

# Build for the connected device with automatic signing, install and launch (owner)
device:
    scripts/device.sh

# Move the engine pin to a commit on desktop main (docs/PLAN.md D.3)
engine-bump SHA:
    scripts/engine-bump.sh {{SHA}}

# build/fixtures/phone-v1.sc for desktop task D5.3
fixture:
    cd rust && cargo test --locked -p sc-mobile --test fixture make_phone_fixture -- --ignored --nocapture

# Release archive for generic iOS (owner uploads)
archive:
    scripts/archive.sh archive

export-ipa:
    scripts/archive.sh export

# App Store screenshots (6.9-inch iPhone, 13-inch iPad) from the debug build into build/store-shots
store-shots:
    scripts/store-shots.sh
