## ADR-XXX: The take's lock is held from `begin` to `finish`; editor check stays in the engine

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.1 (`begin` "takes the
  `ProjectLock`"; `add_tracks` "no editor session open").
- **Context:** `begin` and `finish` are separate FFI calls minutes apart. A `ProjectLock` that
  is dropped when `begin` returns would not protect the take while Swift writes it. The desktop
  editor does not take `ProjectLock`, so `assemble.rs` cannot see an open editor session.
- **Evidence:** `sc_core::folder::ProjectLock` writes `<pid> <token>` and treats a lock whose
  pid is dead as stale; `sc_record::recovery::recover_project` reports `Locked` for a live one.
  `tests/assemble.rs::recovery_*` leave a lock with a dead pid, as after a crash, and the scan
  recovers the take.
- **Decision:** `assemble.rs` keeps the `ProjectLock` from `begin` in a process-wide list until
  `finish` or `discard` for that folder releases it (also when `finish` fails, so a retry or
  the next launch can take it). `add_tracks` takes the lock for its own duration, so it refuses
  a take that is still recording. Checking that no editor session is open on the folder is the
  engine's job (`engine.rs`), before it calls `add_tracks`. No journal is written: recovery works
  from the `project.json` that `begin` writes.
- **Alternatives:** Dropping the lock when `begin` returns (a library rename or delete could
  run during a take); an `Arc<ProjectLock>` handed to Swift (a new FFI object outside the G.2
  surface).
- **Consequences:** `Engine.new`'s stale-lock cleanup must only remove locks whose pid is dead
  (or run before any `begin`), or it would unlock a live take.
