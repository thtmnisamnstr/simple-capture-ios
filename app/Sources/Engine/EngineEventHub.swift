import Dispatch
import EngineFFI
import Foundation
import os

/// Turns the `(name, json)` pairs Rust sends from its own threads into `EngineEvent`s and hands
/// them to subscribers on the main actor, in the order Rust sent them (docs/PLAN.md D.5, trap 17).
///
/// `post` may be called from any thread. It decodes on the calling thread and hops to the main
/// queue; it never calls back into the engine. A payload that does not decode is logged and
/// dropped, never delivered half-read.
@MainActor
final class EngineEventHub {
    typealias Handler = @MainActor (EngineEvent) -> Void

    /// The hub the app hands to `Engine.new` as its `EngineEvents`.
    nonisolated static let shared = EngineEventHub()

    private nonisolated static let log = Logger(subsystem: "com.simplecapture.desktop", category: "events")

    private var handlers: [(id: UInt64, handler: Handler)] = []
    private var streams: [UInt64: AsyncStream<EngineEvent>.Continuation] = [:]
    private var nextID: UInt64 = 0

    /// Payloads that failed to decode since launch (shown in the Lab).
    private(set) var undecodable = 0

    nonisolated init() {}

    /// Entry point for the Rust callback: any thread, returns at once.
    nonisolated func post(name: String, json: String) {
        let result: Result<EngineEvent, any Error>
        do {
            result = .success(try EngineEvent.decode(name: name, json: json))
        } catch {
            Self.log.error(
                "undecodable \(name, privacy: .public) event: \(String(describing: error), privacy: .public)")
            result = .failure(error)
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                switch result {
                case .success(let event): self.deliver(event)
                case .failure: self.undecodable += 1
                }
            }
        }
    }

    /// Sends `event` to every subscriber now. On the main actor only.
    func deliver(_ event: EngineEvent) {
        for (_, handler) in handlers {
            handler(event)
        }
        for c in streams.values {
            c.yield(event)
        }
    }

    /// Calls `handler` for every event until the returned subscription is cancelled.
    @discardableResult
    func subscribe(_ handler: @escaping Handler) -> EngineEventSubscription {
        nextID += 1
        let id = nextID
        handlers.append((id, handler))
        return EngineEventSubscription(hub: self, id: id)
    }

    /// Every event from now on, for `for await` loops; ends when the consuming task is cancelled.
    func events(bufferingNewest limit: Int = 256) -> AsyncStream<EngineEvent> {
        nextID += 1
        let id = nextID
        let (stream, continuation) = AsyncStream<EngineEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(limit))
        streams[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.remove(id) }
        }
        return stream
    }

    var subscriberCount: Int { handlers.count + streams.count }

    fileprivate func remove(_ id: UInt64) {
        handlers.removeAll { $0.id == id }
        streams.removeValue(forKey: id)?.finish()
    }
}

/// A handler registration; `cancel()` stops delivery.
@MainActor
final class EngineEventSubscription {
    private weak var hub: EngineEventHub?
    private let id: UInt64

    fileprivate init(hub: EngineEventHub, id: UInt64) {
        self.hub = hub
        self.id = id
    }

    func cancel() {
        hub?.remove(id)
        hub = nil
    }
}

/// The hub is what Swift passes to `Engine.new(cfg, events)`; Rust calls `onEvent` on its threads.
extension EngineEventHub: nonisolated EngineEvents {
    nonisolated func onEvent(name: String, json: String) {
        post(name: name, json: json)
    }
}
