## ADR-XXX: Record screen behaviour the plan leaves open

- **Status:** Accepted (agent draft, layer 2 record stream; numbered by the integrator).
- **Context:** docs/PLAN.md D.6, D.8 (Record row) and M2.6 fix the Record screen's controls and
  the lifecycle rules, but not: what happens when the camera or microphone is refused, what the
  user sees after an automatic stop, how the preview and level meter get samples, who configures
  `AVAudioSession`, how the orientation lock reaches UIKit, and how the simulator records.
- **Evidence:** the desktop recording bar (`engine/ui/src/routes/Bar.svelte`) uses "Recording",
  "Paused", "Pause recording", "Resume recording", "Stop recording" and `formatElapsed`
  (`engine/ui/src/lib/format.ts`); its onboarding treats camera and microphone as separate,
  optional permissions. AVFoundation's capture session reconfigures the app audio session unless
  `automaticallyConfiguresApplicationAudioSession` is false. iPadOS ignores
  `requestGeometryUpdate` orientation masks for resizable windows. `UIApplication` asks the app
  delegate's `application(_:supportedInterfaceOrientationsFor:)` for the allowed orientations;
  a SwiftUI `App` has no delegate unless one is adapted. app/Tests/Record/RecordModelTests.swift
  and RecordEngineTests.swift exercise each rule below.
- **Decision:**
  1. **Permissions.** An explainer card comes before each system prompt (camera, then
     microphone). The camera is required: refusing shows "Camera access is off" with Open
     Settings (`UIApplication.openSettingsURLString`) and Close; "Not Now" on the camera
     explainer closes the screen. The microphone is optional: "Record Without Sound" or a refusal
     records without a `mic` track, the microphone toggle stays off and tapping it explains how
     to allow it in Settings.
  2. **Modes.** Both, Back, Front; Both only when `AVCaptureMultiCamSession.isMultiCamSupported`
     (the synthetic source always offers it). Mode and microphone are chosen before a take and
     fixed during it (each change builds a new capture source).
  3. **Refusals before a take.** Under 500 MB free (`Recorder.minimumFreeBytes`) Record shows
     "Not enough storage to record. At least 500 MB must be free; N is free now." and does not
     start; thermal `.critical` shows "Your device is too hot to record. Let it cool down, then
     try again.". During a take the recorder's own rules apply (ADR capture-recorder).
  4. **After the take.** A user stop, and a stop because the scene entered the background (inside
     a `UIApplication` background task), call `onDone(dir)` at once. An automatic stop
     (interruption, heat, storage) shows its message on a "Your take is saved" card with Open
     Recording, which then calls `onDone(dir)`, so the message is read before the editor opens.
     Close is hidden while a take runs; leaving the screen mid-take stops and saves it. A failure
     while saving leaves the take for the recovery scan and says so.
  5. **Preview and level.** Before a take, a `PreviewFeed` is the source's sink (synthetic frames
     to an `AVSampleBufferDisplayLayer`, microphone peaks to the meter); Record stops the source
     and the recorder starts it again with itself as sink and the feed as its tap
     (`Recorder.setTap`). Camera previews are `AVCaptureVideoPreviewLayer`s connected by
     `CameraCaptureSource.attachPreview` (explicit connections in a multi-cam session; the front
     preview mirrored) and rotated by an `AVCaptureDevice.RotationCoordinator` per layer. The
     other camera is a circular bubble dragged to the nearest corner, with a VoiceOver action
     "Move to next corner". The level meter is hidden from VoiceOver (an 8-point bar fails the
     44-point hit-area audit); VoiceOver reads the level in the microphone button's value
     ("On, level 40 percent"). The bubble keeps clear of the safe area and of the controls, whose
     heights are measured (they grow with the text size). The mode picker and the status pill
     use one layout (`RowOrColumn`) that is a row when it fits and a column otherwise, so their
     buttons keep their identity when the text size changes (`ViewThatFits` swaps whole
     subtrees, which the Dynamic Type accessibility audit reports as unsupported).
  6. **Audio session.** No app-wide audio session coordinator exists yet, so
     `Record/RecordAudioSession.swift` sets `.playAndRecord` with `.videoRecording` while the
     screen has the microphone on and restores the previous category on leaving. The capture
     sessions use the app's audio session and never configure it
     (`automaticallyConfiguresApplicationAudioSession = false`). With the synthetic source the
     audio session is left alone (no microphone prompt in the simulator).
  7. **Orientation lock.** `OrientationLock` locks to the current interface orientation when
     Record is pressed and unlocks when the take ends or fails. It asks the scene to re-read its
     orientations (`setNeedsUpdateOfSupportedInterfaceOrientations`,
     `requestGeometryUpdate`), and `OrientationLockAppDelegate` returns the lock from
     `application(_:supportedInterfaceOrientationsFor:)`; the app adopts it with
     `@UIApplicationDelegateAdaptor`. Where iPadOS ignores the request (resizable windows) the
     take is still upright, because the capture rotation is frozen while recording.
  8. **Simulator.** The simulator always uses `SyntheticCaptureSource` (device builds with the
     DEBUG argument `-scSyntheticCamera 1` too), sized for the interface orientation (288×512 or
     512×288, a 192×192 bubble) so the simulator's software HEVC encoder keeps up. DEBUG
     arguments `-scRecordStart 1` (start once ready) and `-scRecordPermissions explain|denied`
     (fake answers) make every state reachable for screenshots and UI tests.
  9. **Settings defaults.** The screen starts from the recording defaults Settings stores
     (`RecordingDefaults`, UserDefaults keys `recording.mode`, `recording.microphone`,
     `recording.fps`), read once when the screen opens. A saved Both on a device without
     multi-cam starts on Back. Microphone off in Settings means no microphone explainer or
     prompt until the user turns the microphone on here. The frame rate is used for every
     source (camera and synthetic) and is not changed on this screen. A camera or microphone
     choice made with the Record screen's own buttons is saved back as the new default, as the
     desktop's recording panel saves its choices (`engine/ui/src/routes/Panel.svelte`,
     `api.setSettings`); a microphone turned off by a refusal or by "Record Without Sound" is
     not a choice and is not saved.
- **Alternatives:** opening the editor straight after an automatic stop (the message would be
  lost); requiring the microphone (a refused microphone would block recording entirely); letting
  the capture session configure the audio session (it would override `.videoRecording` and fight
  the editor's playback session); locking orientation with a custom hosting controller (the
  screen is presented by SwiftUI, whose hosting controller is not ours to subclass).
- **Consequences:** the orientation lock only holds once `SimpleCaptureApp` adopts
  `OrientationLockAppDelegate`. When an app-wide audio session coordinator lands,
  `RecordAudioSession` should delegate to it. Camera preview, rotation and the microphone level
  on real hardware are ★ gate items (M2).
