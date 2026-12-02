import EngineFFI
import Foundation
import Testing

/// Spike S4 (docs/PLAN.md M0.4): a function, an object with a method, and a foreign callback
/// that Rust calls from a thread it spawned.
@Suite struct EngineFFITests {
    @Test func versionComesFromRust() {
        #expect(engineVersion().hasPrefix("sc-mobile "))
    }

    @Test func objectMethodsWork() {
        let counter = Counter()
        #expect(counter.bump() == 1)
        #expect(counter.bump() == 2)
    }

    @Test func callbackArrivesFromARustThread() async throws {
        let box = PingBox()
        pingFromThread(events: box)
        let deadline = Date().addingTimeInterval(5)
        while box.received == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let got = try #require(box.received)
        #expect(got.name == "ping")
        #expect(got.json.contains("rust"))
        #expect(got.onMainThread == false)
    }
}

final class PingBox: EngineEvents, @unchecked Sendable {
    private let lock = NSLock()
    private var value: (name: String, json: String, onMainThread: Bool)?

    var received: (name: String, json: String, onMainThread: Bool)? {
        lock.withLock { value }
    }

    func onEvent(name: String, json: String) {
        let main = Thread.isMainThread
        lock.withLock { value = (name, json, main) }
    }
}
