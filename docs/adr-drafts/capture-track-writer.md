## ADR-XXX: Phone track writer settings mirror the desktop writer

- **Status:** Accepted (agent draft, capture stream; numbered by the integrator).
- **Context:** docs/PLAN.md M2.3 asks the Swift `TrackWriter` to mirror every setting of
  `engine/crates/av-apple/src/writer.rs` (`Common::new`, `VideoWriter::create`,
  `AudioWriter::create`) and to list them in an ADR. G.1 fixes the project values
  (`mov_fragmented`, `hevc`/`aac`, `fragment_interval_s: 1.0`, keyframe interval 1.0 s, BT.709
  limited range). M2.3 also allows H.264 in the simulator if the simulator cannot encode HEVC.
- **Evidence:** engine pin c994776: `writer.rs` (`Common::new`, `VideoWriter::create`,
  `AudioWriter::create`, `Common::finish`); `sc_av_apple::DEFAULT_BITS_PER_PIXEL
  = 0.05` (`crates/av-apple/src/lib.rs:23`); `KEYFRAME_INTERVAL_S = 1.0` and the
  `VideoWriterSpec` built in `crates/record/src/session/control.rs`;
  `AudioWriterSpec::aac_bitrate` in `crates/platform/src/media.rs:239`;
  `RecordTuning::gap_threshold_ns = 2_000_000` (`crates/record/src/session/mod.rs:75`) and the
  gap filler in `crates/record/src/session/gapfill.rs`. Simulator test
  `TrackWriterTests.writesThreeSecondsOfVideo` (sc-capture simulator, iOS 26 runtime, Xcode
  27.2) wrote and read back `hvc1`, so the simulator's VideoToolbox encodes HEVC.
- **Decision:** `app/Sources/Capture/TrackWriter.swift` uses, per track file:

  | Setting | Value | Desktop source |
  |---|---|---|
  | Writers | one `AVAssetWriter` per track | one writer per track |
  | File type | `AVFileType.mov` (QuickTime) | `AVFileTypeQuickTimeMovie` |
  | Movie fragment interval | 1.0 s (`max(0.1)`), so the file is fragmented while writing | `setMovieFragmentInterval(frag_s.max(0.1))`, `fragment_interval_s = 1.0` |
  | `shouldOptimizeForNetworkUse` | false | false |
  | `canApply(outputSettings:)` check | yes, error if rejected | yes |
  | `expectsMediaDataInRealTime` | true | true |
  | Session start | `startSession(atSourceTime: .zero)`; samples at file time = recording time | `startSessionAtSourceTime(0)` |
  | Finish | `markAsFinished`, `endSession(atSourceTime: end)` (last video PTS + one frame, or last audio sample end), `finishWriting`; a writer with no samples is cancelled and its file removed | same |
  | Video codec | HEVC (`AVVideoCodecType.hevc`) on devices **and in the simulator** | `VideoCodec::Hevc` for every recording track |
  | Video profile | `kVTProfileLevel_HEVC_Main_AutoLevel` ("HEVC_Main_AutoLevel", 8-bit Main) | `nsstr("HEVC_Main_AutoLevel")` |
  | Width, height | the track's upright size | `spec.size` |
  | Average bit rate | `max(w × h × fps × 0.05, 100 000)` bit/s | `DEFAULT_BITS_PER_PIXEL = 0.05`, `.max(100_000.0)` |
  | Max keyframe interval | `round(fps × 1.0)` frames, at least 1 | `kfi_frames` |
  | Max keyframe interval duration | 1.0 s | `kfi_dur` |
  | Allow frame reordering | false | false |
  | Expected source frame rate | fps | `efps` |
  | Colour properties | primaries ITU-R 709-2, transfer ITU-R 709-2, matrix ITU-R 709-2 | same three keys |
  | Pixel buffer adaptor | `420v` (`kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`), width, height, IOSurface-backed | `PIX_420V`, same attributes |
  | Out-of-order video | a frame whose time is not after the previous one is dropped and counted | error + dropped |
  | Input not ready | the frame (or audio buffer) is dropped and counted; audio then shows as a gap | `Append::NotReady` |
  | Audio format | AAC (`kAudioFormatMPEG4AAC`) | `b"aac "` |
  | Audio sample rate, channels | the track spec (48 000 Hz, 1 channel); mono or stereo only | spec, `channels > 2` rejected |
  | Audio bit rate | `max(clamp(rate × 2, 16 000, 96 000) × channels, 32 000)` = 96 000 for 48 kHz mono | `aac_bitrate`, `.max(32_000)` |
  | Audio timing | sample-count layout from the first buffer (port of `GapFiller`, threshold 2 ms): late buffers get silence in front, early ones lose their overlap; PTS in a sample-rate timescale | `GapFiller`, `append_silence`, `skip_frames` |

  No H.264 fallback is used: the plan's `#if targetEnvironment(simulator)` H.264 escape hatch was
  not needed because HEVC encodes in the simulator.
- **Alternatives:** H.264 in the simulator (allowed by M2.3, rejected: it would make the simulator
  test a different codec path from the device for no reason); writing whole `CMSampleBuffer`s
  with retimed video (rejected: the pixel-buffer adaptor gives the same file time and is what the
  desktop does).
- **Consequences:**
  - The finished file is not fragmented: `finishWriting` rewrites it as `ftyp wide mdat moov`
    (observed in the simulator). Fragments exist only while writing, which is what crash recovery
    needs. The simulator test therefore checks for `moov` + `moof` boxes on disk *before*
    `finishWriting`, then checks codec, size and duration of the finished file through
    `AVURLAsset`. The desktop writer behaves the same way (same AVFoundation call).
  - M2.3 named the engine's `probe` through a debug FFI call; no such FFI exists yet, so the check
    uses AVFoundation. When `Engine` exposes a probe, the same test should also call it.
  - The simulator HEVC encoder prints "unrecognised property key" to the console; the written
    files are correct (`hvc1`, right size and duration). Check the device console at the M2 gate.
