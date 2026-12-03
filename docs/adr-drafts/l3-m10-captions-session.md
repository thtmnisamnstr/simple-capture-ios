## ADR-XXX: The phone's caption session actions, written before the desktop's

- **Status:** Accepted (2026-12-02, layer 3 stream m10). Implements docs/PLAN.md M10.1 and G.7;
  the plan says to port the desktop's `app/src/captions.rs` (D7.3), which does not exist yet.
- **Context:** The engine pin used for M10 carries `sc_core::captions` (D7.1: `Word`,
  `to_timeline`, `group`, `fingerprint`, `CaptionMarker`, `OutputCaptions`) and `SCSpeech` (D7.2),
  but no editor actions. The plan fixes what they do (G.7) but not their argument and reply
  shapes, nor the caption look beyond "a bottom-centre preset using the `words` in-animation".
- **Evidence:** `rust/sc-mobile/tests/captions.rs` (6 tests: status, no-sound, the WAV's format
  and timing, generate + one-step undo + edit keeps the key + remove, regenerate after a cut from
  the cache, save and reopen); `json_fixtures.rs` writes `editor-captions-*.json`; the app's
  `CaptionsModelTests` drive the same actions through the real engine.
- **Decision:**
  - Modelled on the desktop's `editor_silences` action: plain `call` actions on the editor
    session, no events (the phone runs recognition in Swift, so there is no helper to report
    progress). `captions_status {}`, `captions_audio {track?}`, `captions_apply
    {transcript, track?}` or `{locale, track?}`, `captions_remove {}`; shapes in docs/FFI.md.
  - The WAV covers the whole recording from recording time 0 (silence where the track has no
    samples, via `TrackAudio::open`), so transcript times are recording times with no offset.
    When a recording has several tracks of the chosen kind they are summed (segments never
    overlap); the marker names the kind, as `CaptionMarker.track` does.
  - `captions_apply` with a transcript caches it as `thumbs/transcript-v1-<track>-<locale>.json`
    and deletes the WAV; with only `locale` it reads the cache (Regenerate needs no recognizer).
    Locales are limited to letters, digits, `-` and `_` because they name a file.
  - Generate and Remove are each one `History::commit` of a document built by sequential
    `sc_core::edit::apply` calls (`DeleteText` of every item with the `caption` key, then one
    `UpsertText` per caption), with the history sealed before and after so the step never
    merges with a neighbour. `output.captions` is written with `OutputCaptions::new` on the
    document the captions were placed on.
  - Look: Inter 700 at 60 px (1080p), white, a 60 % black per-line box, centred at y = 0.86;
    in-animation `words`, linear, lasting until the last word's start × n/(n−1) (so word k of n
    appears near when it is said), clamped to 0.1 s … the caption's length; no out-animation.
  - `Engine::with_session` and `Engine::doc_changed` in `editor.rs` became `pub(crate)` so the
    new module can use them.
- **Alternatives:** A `captions_generate` action that runs recognition from Rust (impossible on
  the phone: SpeechAnalyzer is Swift-only); trimming the WAV to the track's first sample and
  adding an offset (one more number to get wrong across the boundary); one undo step per caption
  (G.7 forbids it); copying a desktop text preset unchanged (none of them is a caption look).
- **Consequences:** When the desktop's D7.3 lands, its action shapes should match these or the
  difference gets its own ADR and an engine bump. A WAV of a two-hour recording is about 230 MB
  in `thumbs/` until `captions_apply` deletes it (Swift also deletes it when recognition fails).
