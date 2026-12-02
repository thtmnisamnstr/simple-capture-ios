## ADR-XXX: How the phone's Captions panel drives SCSpeech

- **Status:** Accepted (2026-12-02, layer 3 stream m10). docs/PLAN.md M10.3, M10.4, G.7.
- **Context:** The panel must offer a language, "Download from Apple" when the model is missing,
  Generate with progress, Regenerate when the clips changed, and Remove; tests must never use a
  microphone, a model or the network. The desktop's `CaptionsPanel.svelte` does not exist yet.
- **Evidence:** `app/Tests/Captions/CaptionsModelTests.swift` (real engine, fake recognizer:
  generate, one-step undo, remove, edit keeps the key and restyles, regenerate from the cache,
  download only from the button, language default, the environment fake);
  `app/UITests/CaptionsUITests.swift` (the panel on the demo project with `SC_CAPTIONS_FAKE`).
- **Decision:**
  - `CaptionsModel` (in `app/Sources/Captions/`) holds the panel's state over a two-method
    `CaptionsEngine` protocol (`call`, `absorb`), which `EditorModel` already satisfies.
  - Generate: `captions_audio` → `Transcriber.transcribe` → `captions_apply`, with a step label
    ("Reading the sound…", "Recognizing speech on this device…", "Placing captions…");
    SpeechAnalyzer reports no fraction for a file, so only the download shows a percentage.
    Generate is always offered once the model is installed ("Generate Again" when captions
    exist; it replaces them). Regenerate appears only when `captions_status.regenerate` is
    true and uses the saved transcript, recognizing again only when none is saved for the
    language. `transcribe` never downloads; only the "Download from Apple" button calls
    `Transcriber.download`.
  - Language: the stored captions' language, else the device's, else one with the same
    language code, else `en-US`, else the first supported. The picker marks languages whose
    model is on the device.
  - Debug builds read `SC_CAPTIONS_FAKE` (a transcript path or the JSON itself) and
    `SC_CAPTIONS_FAKE_MODEL=missing` and use `FakeRecognizer`; release builds always use
    `Transcriber.system()`.
  - The local package `../engine/apple/SimpleCaptureKit` is added once in `project.yml`, with the
    `SCSpeech` product linked into the app target only. The unit-test bundle imports `SCSpeech`
    through its host app; linking the static product into the test bundle too would load two
    copies of its types.
- **Alternatives:** Running recognition inside the panel view (untestable); downloading the model
  when Generate is pressed (trap 32 forbids it); hiding Generate while captions exist (a user who
  picks another language could not caption again).
- **Consequences:** Another stream adds the same package for `SCLink`; the integrator keeps one
  `packages:` entry and adds that product next to `SCSpeech`.
