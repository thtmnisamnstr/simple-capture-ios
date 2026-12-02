## ADR-XXX: Pause, resume and stop read the clock inside the recorder's lock

- **Status:** Accepted (agent draft, layer 2 record stream; numbered by the integrator).
- **Context:** `RecorderTests.recordsWithAPauseAndFinishes` failed under machine load:
  `main.frames + main.dropped` was 63 where the test allowed at most
  `floor((stop − t0 − paused) / frameNs) + 1 = 62`.
- **Evidence:** two separate causes.
  1. *Code.* `Recorder.pause()`, `resume()` and the stop read `HostTime.nowNs()` before taking the
     lock that `captureVideo`/`captureAudio` hold while judging a sample. Under load the recorder
     queue could judge a frame presented after the press but before the pause was recorded: the
     frame was kept with `rec = h − t0` and the next frame after Resume got an earlier `rec`
     (the writer then counted it dropped), so one extra frame was counted at the pause edge.
     Resume had the mirror race (a frame after the resume dropped as "paused").
  2. *Test model.* The synthetic main frames sit on the grid `t0 + k × frameNs`, and the recorder
     keeps exactly the grid points in `[t0, pause start)` and `[pause end, stop)`. Each span
     rounds up on its own, so the correct count is between `floor(total)` and
     `floor(total) + 2`; the test's `± 1` around `floor` was wrong even with a perfect recorder
     (spans of 30.1 and 30.1 frames keep 31 + 31 = 62 frames, `floor(60.2) + 1 = 61`).
- **Decision:** pause, resume and stop now read the host clock while holding the lock. A sample
  judged before the press therefore has a presentation time before the press (samples are
  delivered after they are presented), so no sample crosses an edge. The test computes the exact
  number of grid points in each kept span (`RecorderTests.gridFramesKept`, itself unit-tested)
  and requires `frames + dropped` to equal it, with no tolerance.
- **Alternatives:** widening the tolerance to `+ 2` (hides the race); stamping the pause with the
  host time of the last judged frame (couples the clock to one track).
- **Consequences:** the pause edge is exact to the nanosecond of the press for every track; a
  regression shows up as a count mismatch, not a flake.
