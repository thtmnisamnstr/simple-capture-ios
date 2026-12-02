## ADR-XXX: Track start offsets come from what the decoder reports

- **Status:** Proposed (2026-12-01). Replaces the two formulas in docs/PLAN.md G.1 `finish`
  ("video tracks: `first_sample_offset_ns = first_sample_rec_ns − (first in-file PTS)`; audio
  tracks: `first_sample_offset_ns = first_sample_rec_ns`") and refines trap 12.
- **Context:** G.3 has every Swift writer start its session at file time 0 and stamp each sample
  with its recording time, so a track whose first sample arrives late starts late inside its
  file. G.1's formulas assumed the audio reader starts its output at the first sample and that
  the first in-file PTS can be read back. M2.1 asks for a sync test that proves the formulas
  through the player.
- **Evidence:** Host test on this Mac with `sc_av_apple::writers()` / `decoder()` (the code the
  phone runs): a video track written from file time 200 ms decodes as a blank frame at file time
  0 (the empty edit before the first sample) and then the real frames at 200 ms, 233 ms, …; an
  audio track written from 300 ms reads from file time 0 with 300 ms of silence
  (`first_sample_file_ns() == 0`, a click written at 1.0 s comes out at sample 48 000). With
  G.1's formulas taken literally, `tests/assemble.rs::sync_mov` heard the click at 1.300 s
  instead of 1.000 s (the microphone late by its own start), and the camera would have been
  late by its start too, because the first frame the reader reports is the blank one at 0. The
  `.sctrk` reader, by contrast, starts audio at the first sample, where G.1's audio formula is
  right.
- **Decision:** One formula for both kinds, written in terms of what each reader reports:
  `first_sample_offset_ns = first_sample_rec_ns − first_in_file_pts + reader_origin`, where
  `first_in_file_pts = first_sample_rec_ns` by the G.3 contract (it cannot be read back through
  `Decoder`), the video reader's origin is 0 (it reports file time) and the audio reader's origin
  is `AudioReader::first_sample_file_ns()`. So video tracks get 0 and audio tracks get the
  reader's origin: 0 for AVFoundation files, the first sample's time for `.sctrk`, which is G.1's
  audio formula. The two kinds still differ (trap 12). `duration_ns` is the probed end minus the
  reader origin, so every track ends at recording time `offset + duration` = its file's end.
  `sync_mov` and `sync_sctrk` prove a click and its video frames line up through
  `TimelineAudio` and `TimelineVideo`, with the camera starting at 500 ms and the microphone at
  300 ms.
- **Alternatives:** G.1 literally (fails `sync_mov` by the start offset of each late track);
  Swift starting each writer's session at its first sample (breaks G.3's "every writer starts at
  zero" and the import path); reading the first packet's PTS (not available through the
  `Decoder` trait, and the engine is not edited).
- **Consequences:** Swift must keep G.3 exactly (file time = recording time, session at zero).
  A take recovered after a crash keeps the offsets `begin` wrote (0), which is already right for
  AVFoundation files. `first_sample_rec_ns` still matters for `.sctrk` audio and is kept in the
  JSON contract.
