import EngineFFI
import Foundation

/// The Swift implementation of the Rust `EngineEvents` callback (docs/PLAN.md G.2). Rust calls
/// `onEvent` on its own threads; this only forwards the raw pair to the handler, which decodes the
/// JSON and hops to the main actor. It never calls back into the engine (trap 17).
nonisolated final class EngineEventSink: EngineEvents, @unchecked Sendable {
    typealias Handler = @Sendable (_ name: String, _ json: String) -> Void

    private let lock = NSLock()
    private var handlers: [UUID: Handler] = [:]

    @discardableResult
    func subscribe(_ handler: @escaping Handler) -> UUID {
        let id = UUID()
        lock.withLock { handlers[id] = handler }
        return id
    }

    func unsubscribe(_ id: UUID) {
        lock.withLock { _ = handlers.removeValue(forKey: id) }
    }

    func onEvent(name: String, json: String) {
        let hs = lock.withLock { Array(handlers.values) }
        for h in hs { h(name, json) }
    }
}
