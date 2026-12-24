import Foundation
import Testing

@testable import SimpleCapture

/// ADR-090: one iOS continued task holds this device's copies while the phone is locked.
@MainActor
@Suite struct ContinuedCopyTests {
    @MainActor final class FakeTask: ContinuedCopy.Running {
        var shown: [String] = []
        var finished: Bool?
        func show(title: String, subtitle: String, fraction: Double?) { shown.append("\(title) \(subtitle)") }
        func finish(success: Bool) { finished = success }
    }

    @MainActor final class System {
        var ids: [String] = []
        var cancelled: [String] = []
        var accepts = true
        var front = true
        var launch: (@MainActor (any ContinuedCopy.Running) -> Void)?
        var expire: (@MainActor () -> Void)?

        var starter: ContinuedCopy.Starter {
            .init(
                start: { id, _, _, launched, expired in
                    self.ids.append(id)
                    self.launch = launched
                    self.expire = expired
                    return self.accepts
                }, cancel: { self.cancelled.append($0) }, inFront: { self.front })
        }
    }

    @Test func oneTaskCoversCopiesOneAfterAnother() async throws {
        let system = System()
        let c = ContinuedCopy(starter: system.starter, linger: .milliseconds(80))
        c.copying("Sending \u{201C}A\u{201D}…", fraction: 0)
        let id = try #require(system.ids.first)
        #expect(id.hasPrefix(ContinuedCopy.idPrefix))
        let task = FakeTask()
        system.launch?(task)
        #expect(c.isRunning)
        c.copying("Sending \u{201C}A\u{201D}…", fraction: 0.42)
        #expect(task.shown.last == "Sending \u{201C}A\u{201D}… 42%")
        c.idle()
        c.copying("Sending \u{201C}B\u{201D}…", fraction: 0)
        try await Task.sleep(for: .milliseconds(160))
        #expect(system.ids.count == 1 && task.finished == nil, "the pause between two copies keeps it")
        c.idle()
        try await Task.sleep(for: .milliseconds(200))
        #expect(task.finished == true)
        #expect(!c.isRunning)
        c.copying("Sending \u{201C}C\u{201D}…", fraction: nil)
        #expect(system.ids.count == 2 && system.ids[0] != system.ids[1], "an id is registered once")
    }

    @Test func aRefusedOrStoppedTaskIsNotAskedForAgainDuringTheCopy() throws {
        let system = System()
        system.accepts = false
        let c = ContinuedCopy(starter: system.starter)
        c.copying("Sending…", fraction: 0)
        c.copying("Sending…", fraction: 0.5)
        #expect(system.ids.count == 1 && !c.isRunning)
        c.idle()

        system.accepts = true
        var stopped = 0
        c.onStopped = { stopped += 1 }
        c.copying("Sending…", fraction: 0)
        let task = FakeTask()
        system.launch?(task)
        system.expire?()
        #expect(stopped == 1 && task.finished == false && !c.isRunning)
        c.copying("Sending…", fraction: 0.6)
        #expect(system.ids.count == 2)
    }

    @Test func nothingIsAskedForFromTheBackground() {
        let system = System()
        system.front = false
        let c = ContinuedCopy(starter: system.starter)
        c.copying("Sending…", fraction: 0)
        #expect(system.ids.isEmpty)
    }
}
