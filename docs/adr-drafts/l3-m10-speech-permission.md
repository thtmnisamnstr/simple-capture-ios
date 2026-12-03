## ADR-XXX: No speech-recognition usage string until a device shows it is needed

- **Status:** Accepted, provisional until ★ Gate M10 (2026-12-02, layer 3 stream m10).
  docs/PLAN.md M10.2.
- **Context:** M10.2 asks whether iOS asks for speech-recognition permission when
  `SpeechAnalyzer` + `SpeechTranscriber` transcribe a file, and to add
  `NSSpeechRecognitionUsageDescription` only if it does. The simulator cannot run the real
  recognizer reliably, so the real answer comes from the owner's device.
- **Evidence:** The iOS 27.2 SDK's Speech headers mention authorization and the usage key only
  for `SFSpeechRecognizer` (`requestAuthorization`: "The prompt includes the custom message you
  specify in the `NSSpeechRecognitionUsageDescription` key"); the `SpeechAnalyzer` /
  `SpeechTranscriber` Swift interface has no authorization API or note. WWDC25 session 277's
  file-transcription example creates `SpeechTranscriber`, `SpeechAnalyzer` and calls
  `analyzeSequence(from: file)` with no authorization step; its only permission step is the
  microphone, for live audio. Apple's documentation pages could not be read as text from this
  machine, so this rests on the SDK and the session transcript.
- **Decision:** `app/project.yml` gets no `NSSpeechRecognitionUsageDescription`. The app never
  calls `SFSpeechRecognizer.requestAuthorization`.
- **Alternatives:** Adding the string anyway (harmless to App Review, but the plan says only if
  required, and it would make a later prompt look expected).
- **Consequences:** If the device shows a prompt or the app is terminated for a missing purpose
  string when Generate runs, add exactly "simple-capture turns the speech in your recording into
  captions on this device." under `NSSpeechRecognitionUsageDescription` in `app/project.yml`
  and record the result here (manual test CAP-2).
