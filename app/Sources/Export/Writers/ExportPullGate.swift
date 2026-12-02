import Foundation

/// Pause, cancel and in-flight bookkeeping shared by the export writers. A pull loop calls
/// `enter(generation:)` before asking the source for a frame and `leave()` once the frame is
/// written. `pause()` returns only after every pull in flight has finished, so no rendering runs
/// once the scene has resigned active (docs/PLAN.md D.6, Part I trap 16).
nonisolated final class ExportPullGate: @unchecked Sendable {
    private let cond = NSCondition()
    private var paused = false
    private var stopped = false
    private var inFlight = 0
    private var current: Int = 0
    private var awayInGeneration = false

    var isPaused: Bool { cond.withLock { paused } }
    var isStopped: Bool { cond.withLock { stopped } }
    var generation: Int { cond.withLock { current } }

    /// True when `pause()` was called at any point since `beginGeneration()`.
    var wasAwayThisGeneration: Bool { cond.withLock { awayInGeneration } }

    /// Starts a new attempt; pulls tagged with an older generation are refused from now on.
    @discardableResult
    func beginGeneration() -> Int {
        cond.withLock {
            current += 1
            awayInGeneration = paused
            cond.broadcast()
            return current
        }
    }

    /// Blocks while paused. Returns false when the gate is stopped or `generation` is stale; the
    /// caller then returns without pulling and must not call `leave()`.
    func enter(generation: Int) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        while paused && !stopped && generation == current {
            cond.wait()
        }
        guard !stopped, generation == current else { return false }
        inFlight += 1
        return true
    }

    func leave() {
        cond.withLock {
            inFlight -= 1
            cond.broadcast()
        }
    }

    /// Stops new pulls and waits (up to `timeout`) for the ones in flight. Returns false on timeout.
    @discardableResult
    func pause(timeout: TimeInterval = 5) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        paused = true
        awayInGeneration = true
        return drainLocked(timeout: timeout)
    }

    func resume() {
        cond.withLock {
            paused = false
            cond.broadcast()
        }
    }

    /// Refuses every later pull and waits (up to `timeout`) for the ones in flight.
    @discardableResult
    func stop(timeout: TimeInterval = 5) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        stopped = true
        cond.broadcast()
        return drainLocked(timeout: timeout)
    }

    /// Waits (up to `timeout`) until no pull is in flight, without changing the state.
    @discardableResult
    func waitIdle(timeout: TimeInterval = 5) -> Bool {
        cond.lock()
        defer { cond.unlock() }
        return drainLocked(timeout: timeout)
    }

    private func drainLocked(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while inFlight > 0 {
            if !cond.wait(until: deadline) { return inFlight == 0 }
        }
        return true
    }
}
