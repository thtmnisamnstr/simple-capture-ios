import Dispatch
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

    /// The app's hub. The FFI entry point is `EngineEventSink` (app/Sources/Bridge), whose single
    /// subscriber forwards to `post(name:json:)`; the hub itself is not an `EngineEvents`.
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

    /// Every event from now on, for `for await` loops. The registration ends when the consuming
    /// task is cancelled, or when the loop exits (`break`, `return`) and its iterator is released;
    /// the hub never keeps a stream alive on its own.
    func events(bufferingNewest limit: Int = 256) -> EngineEventStream {
        nextID += 1
        let id = nextID
        let (stream, continuation) = AsyncStream<EngineEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(limit))
        streams[id] = continuation
        let release: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.remove(id) }
        }
        continuation.onTermination = { _ in release() }
        return EngineEventStream(base: stream, release: release)
    }

    var subscriberCount: Int { handlers.count + streams.count }

    fileprivate func remove(_ id: UInt64) {
        handlers.removeAll { $0.id == id }
        streams.removeValue(forKey: id)?.finish()
    }
}

/// The sequence `EngineEventHub.events()` returns. Only its iterator holds the lease whose release
/// unregisters the stream, so leaving a `for await` loop early unregisters it even while the
/// sequence value is still in scope. A sequence dropped without being iterated ends through
/// `AsyncStream`'s own termination. Single consumer, like `AsyncStream`.
nonisolated struct EngineEventStream: AsyncSequence, Sendable {
    typealias Element = EngineEvent
    typealias Failure = Never

    final class Lease: Sendable {
        private let release: @Sendable () -> Void

        init(_ release: @escaping @Sendable () -> Void) { self.release = release }

        deinit { release() }
    }

    struct Iterator: AsyncIteratorProtocol {
        typealias Element = EngineEvent
        typealias Failure = Never

        var base: AsyncStream<EngineEvent>.Iterator
        let lease: Lease

        mutating func next() async -> EngineEvent? {
            await base.next()
        }

        mutating func next(isolation actor: isolated (any Actor)?) async -> EngineEvent? {
            await base.next(isolation: actor)
        }
    }

    let base: AsyncStream<EngineEvent>
    let release: @Sendable () -> Void

    func makeAsyncIterator() -> Iterator {
        Iterator(base: base.makeAsyncIterator(), lease: Lease(release))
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
