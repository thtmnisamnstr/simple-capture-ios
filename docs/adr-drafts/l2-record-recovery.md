## ADR-XXX: How a crashed take reaches the Library, and how it is tested

- **Status:** Accepted (agent draft, layer 2 record stream; numbered by the integrator).
- **Context:** docs/PLAN.md M2.7: a take interrupted by a crash appears in the Library with
  "Recovered"; the check is a simulator test that kills the app mid-take and relaunches.
- **Evidence:** `assemble::begin` writes `project.json` in state `recording` before the first
  frame; `Engine::start` removes stale `.lock` files and runs `sc_record::recovery::scan`, which
  rewrites the state to `recovered`; `library` reports `state` from `project.json`, and docs/FFI.md
  says to badge "Recovered" when `state == "recovered"`. The phone's track files are fragmented
  QuickTime with one-second fragments, so a killed writer leaves every finished fragment
  readable. `RecordEngineTests.aTakeCutShortByACrashIsRecoveredAtTheNextLaunch` (real engine,
  writers never finished, a second `Engine` on the same folders) and the UI test
  `RecordFlowTests.testATakeCutShortByKillingTheAppIsRecovered` (`XCUIApplication.terminate()`
  mid-take, relaunch) both find the take `recovered`.
- **Decision:** no Rust change: the existing launch scan already marks the Library JSON. The
  Record screen does nothing at launch. The UI test reads the app's `project.json` from the
  simulator's container (the runner finds the app's container by its metadata plist), so it does
  not depend on the Library screen's accessibility identifiers.
- **Alternatives:** a debug launch argument that lists the Library on the Record screen (test
  code in the product); a Rust journal for recovery (not needed, G.1).
- **Consequences:** the "Recovered" badge itself is the Library screen's job; what this stream
  guarantees is that the item's `state` is `recovered`. Up to the last second of a crashed take
  (the unfinished fragment) is lost.
