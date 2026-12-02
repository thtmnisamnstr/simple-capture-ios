## ADR-XXX: Import re-encode and "Add yourself afterward" choices the plan leaves open

- **Status:** Accepted (agent draft, layer-2 import stream; numbered by the integrator).
- **Context:** docs/PLAN.md D.7, D.8, G.1 (import rows), G.3 (last bullet), M7.1, M7.2, M7.4 and
  traps 9 and 10 fix what import and Add Yourself must produce but leave open: the output frame
  rate and size, how timestamps are re-based, the project title, what happens to a failed
  import, how Photos' screen-recording subtype is read without a Photos permission, what the
  player plays during Add Yourself, and how the start host time is chosen. The desktop app has
  no import or add-yourself feature to copy.
- **Evidence:** `AVVideoComposition` renders at `frameDuration` and converts colour to the
  composition's primaries, transfer function and matrix, tone-mapping HDR when they are SDR
  BT.709. `AVMutableVideoComposition` and its instruction classes are deprecated in the iOS 26
  SDK (the deployment target), so the `AVVideoComposition.Configuration` API is used.
  `PHAsset.fetchAssets(withLocalIdentifiers:)` returns nothing without Photos read access; the
  photo picker gives an item identifier only with `photoLibrary: .shared()`. A phone project's
  track files all have file time equal to recording time (G.3; docs/adr-drafts/assemble-offsets.md).
  The simulator tests in app/Tests/Import and app/Tests/AddYourself exercise every rule below.
- **Decision:**
  1. **Constant frame rate.** Imports come out at the clip's nominal rate rounded to a whole
     number, clamped to 1…60 (30 when unknown). Variable-rate screen recordings become 60 fps;
     slow-motion clips play at 60.
  2. **Size.** The upright size of the clip (the `preferredTransform` applied and moved back to
     the origin), rounded down to even numbers, scaled down so the long side is at most 3840
     (4K UHD). `ScreenSettings.resolution` stays `native`.
  3. **Colour.** The composition carries BT.709 primaries, transfer function and matrix; the
     reader asks for `420v`; every frame is tagged BT.709 before the HEVC `TrackWriter`. HDR is
     tone-mapped by AVFoundation.
  4. **Timestamps.** The first video frame's time is file time zero for both tracks; audio
     before it is trimmed. The reader's time range ends at the video track's end, which is the
     project's length. `t0_host_ns` is the host time when the re-encode started (it has no other
     meaning for an import).
  5. **Audio.** Every audio track mixed by `AVAssetReaderAudioMixOutput` to 48 kHz stereo float
     LPCM, written by the AAC `TrackWriter` (`device_audio`, 192 kbit/s). A clip without sound
     has no `device_audio` track.
  6. **Title.** Imported projects are titled "Screen recording" or "Video".
  7. **Failure.** A failed or cancelled import calls `recording_discard`, so nothing is left for
     the recovery scan. Leaving the app during an import cancels it with a message (the encoder
     cannot run in the background).
  8. **Free space.** The export rule (`ExportSpaceCheck`): 500 MB plus the estimated size of the
     re-encoded tracks (recorder bitrate × length), with the shortfall in the message.
  9. **Screen recording or video.** Photos' `videoScreenRecording` subtype decides when the app
     already has Photos read access; otherwise the button the user chose. The app never asks for
     Photos read access for this.
  10. **Add Yourself playback.** The player plays an `AVMutableComposition` of the main video and
      every playable sound track, each inserted at its own file time, over the whole recording
      (not the edited timeline: tracks are in recording time). `.sctrk` projects cannot be played.
  11. **Start time.** `T` = now + 350 ms after the camera has started and the player has
      prerolled; `recorder.arm(t0 = T)` then `setRate(1, time: .zero, atHostTime: T)`. Samples
      before `T` and after `T + clip length` are dropped. Stop is allowed early.
  12. **Headphones.** Wired, Bluetooth A2DP, LE and HFP outputs count as headphones. The audio
      session is play-and-record (`.videoRecording`, A2DP allowed) during the take and restored
      after; a route change during the take re-applies the rule at once.
  13. **Simulator.** The synthetic source at 288×512 stands in for the front camera.
  14. **Leaving the app during Add Yourself** stops the take and adds what was recorded (as a
      recording does on "scene entered background", D.6); a camera interruption does the same.
- **Alternatives:** Keeping the clip's own frame timing (variable rate): rejected, the plan asks
  for constant project conventions. A custom compositor for tone mapping: unnecessary.
  `AVAssetExportSession`: cannot write through the recorder's `TrackWriter`. Asking for Photos
  read access to detect screen recordings: the plan says no Photos permission.
- **Consequences:** Imports always cost a full re-encode (slow for long 4K clips; a ★ gate item).
  Add Yourself records against the unedited recording.
