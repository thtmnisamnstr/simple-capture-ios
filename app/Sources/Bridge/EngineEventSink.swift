import EngineFFI
import Foundation

/// The Swift implementation of the Rust `EngineEvents` callback (docs/PLAN.md G.2). Rust calls
/// `onEvent` on its own threads; this only forwards the raw pair to the handler, which decodes the
/// JSON and hops to the main actor. It never calls back into the engine (trap 17).
nonisolated final class EngineEventSink: EngineEvents, @unchecked Sendable {
    typealias Handler = @Sendable (_ name: String, _ json: String) -> Void

    private let lock = NSLock()
    private var handlers: [Handler] = []

    func subscribe(_ handler: @escaping Handler) {
        lock.withLock { handlers.append(handler) }
    }

    func onEvent(name: String, json: String) {
        let hs = lock.withLock { handlers }
        for h in hs { h(name, json) }
    }
}
