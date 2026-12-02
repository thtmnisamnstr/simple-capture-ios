## ADR-XXX: `engine-log` from a hand-written `tracing` subscriber

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (`engine-log` event).
- **Context:** G.2 names an `engine-log` event without a payload. The engine crates and the ported session code log with `tracing`; `tracing-subscriber` is not a dependency of `sc-mobile` and C.3 forbids adding one.
- **Evidence:** `tracing` exposes the `Subscriber` and `field::Visit` traits itself.
- **Decision:** `Engine::new` installs (once per process) a small global subscriber that forwards every event at info level or above as `engine-log` `{level, target, message}` to the newest engine's callback; structured fields are appended to the message as `key=value`. Spans are ignored.
- **Alternatives:** Only explicit `emit("engine-log")` calls (loses every engine-crate warning); adding `tracing-subscriber` (new dependency).
- **Consequences:** Swift can route `engine-log` to `os_log` and the Lab screen. Debug and trace levels are dropped at the source.
