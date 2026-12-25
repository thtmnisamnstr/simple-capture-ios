import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// ADR-091 and ADR-093: New Recordings between two devices in one process over 127.0.0.1.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(4)))
struct AutoSendTests {
    private let base = DeviceLinksTests()

    @MainActor private final class Rig {
        let envA: EngineTestEnvironment
        let envB: EngineTestEnvironment
        let a: LinkService
        let b: LinkService
        let links: DeviceLinks
        let macB: PairedMac
        let center: NotificationCenter
        let defaults = UserDefaults(suiteName: "auto-\(UUID().uuidString)")!

        init(
            _ envA: EngineTestEnvironment, _ envB: EngineTestEnvironment, _ a: LinkService, _ b: LinkService,
            _ links: DeviceLinks, _ macB: PairedMac, _ center: NotificationCenter
        ) {
            (self.envA, self.envB, self.a, self.b) = (envA, envB, a, b)
            (self.links, self.macB, self.center) = (links, macB, center)
        }

        var outbox: URL { envA.root.appendingPathComponent("outbox", isDirectory: true) }
        var libraryA: EngineLibraryBackend { EngineLibraryBackend(client: envA.client) }
        var libraryB: EngineLibraryBackend { EngineLibraryBackend(client: envB.client) }

        func auto(pause: Duration = .milliseconds(20)) -> AutoSend {
            AutoSend(links: links, outbox: outbox, defaults: defaults, pause: pause)
        }

        /// A recording of `megabytes`, large enough to change something while it is copied.
        func recording(megabytes: UInt64 = 0) async throws -> String {
            let dir = try await envA.makeDemo(seconds: 1)
            guard megabytes > 0 else { return dir }
            let f = URL(fileURLWithPath: dir).appendingPathComponent("tracks/pad.bin")
            FileManager.default.createFile(atPath: f.path, contents: nil)
            let h = try FileHandle(forWritingTo: f)
            try h.truncate(atOffset: megabytes << 20)
            try h.close()
            return dir
        }

        /// A way to B on which a copy stops partway until the relay lets go.
        func heldWayToB() async throws -> (HeldRelay, LinkEndpoint) {
            let relay = try HeldRelay(to: #require(b.port), holdingAfter: 200 << 20)
            return (relay, try await relay.start())
        }

        /// Lets the rest through once A has stopped `copy`: anything still sent would arrive.
        func letGo(_ relay: HeldRelay, afterStopping copy: PeerSession) async throws {
            try await LinkFixtures.waitUntil("the copy stops", timeout: .seconds(20)) { !copy.isBusy }
            relay.letGo()
        }

        func waitForCopy() async throws {
            try await LinkFixtures.waitUntil("copying", timeout: .seconds(60)) {
                (self.links.busySessions.first?.workingFraction ?? 0) > 0.05
            }
        }
    }

    private func rig() async throws -> Rig {
        let envA = try EngineTestEnvironment()
        let envB = try EngineTestEnvironment()
        let center = NotificationCenter()
        let a = base.device(envA, center)
        let b = base.device(envB, center)
        let (links, macB, _) = try await base.pair(a, b)
        return Rig(envA, envB, a, b, links, macB, center)
    }

    private func done(_ r: Rig) {
        base.cleanUp(r.a, r.center)
        base.cleanUp(r.b, r.center)
        r.envA.remove()
        r.envB.remove()
    }

    @Test func offStopsTheCopyUnderWay() async throws {
        let r = try await rig()
        defer { done(r) }
        let dir = try await r.recording(megabytes: 1000)
        let auto = r.auto()
        let (relay, there) = try await r.heldWayToB()
        defer { relay.stop() }
        auto.endpoint = { _ in there }
        auto.choose(r.macB.device_id)
        auto.recorded(dir)
        try await r.waitForCopy()
        let copy = try #require(r.links.busySessions.first)
        #expect(!copy.mayContinueInBackground, "nobody started it")
        auto.choose(nil)
        try await LinkFixtures.waitUntil("the copy ends", timeout: .seconds(5)) {
            r.links.busySessions.isEmpty
        }
        try await r.letGo(relay, afterStopping: copy)
        try await Task.sleep(for: .seconds(1))
        #expect(try await r.libraryB.library().items.isEmpty)
        #expect(auto.waiting == 0 && auto.problem == nil)
    }

    @Test func anotherDeviceGetsWhatTheFirstWasStillBeingSent() async throws {
        let r = try await rig()
        defer { done(r) }
        let envC = try EngineTestEnvironment()
        let c = base.device(envC, r.center)
        defer {
            base.cleanUp(c, r.center)
            envC.remove()
        }
        let (_, macC, _) = try await base.pair(r.a, c)
        let dir = try await r.recording(megabytes: 1000)
        let auto = r.auto()
        let (relay, toB) = try await r.heldWayToB()
        defer { relay.stop() }
        let (toC, idC) = (try base.endpoint(c), macC.device_id)
        auto.endpoint = { $0.device_id == idC ? toC : toB }
        auto.choose(r.macB.device_id)
        auto.recorded(dir)
        try await r.waitForCopy()
        let copy = try #require(r.links.busySessions.first)
        auto.choose(idC)
        #expect(auto.waiting == 1)
        try await r.letGo(relay, afterStopping: copy)
        try await LinkFixtures.waitUntil("sent", timeout: .seconds(60)) { auto.waiting == 0 }
        #expect(try await r.libraryB.library().items.isEmpty)
        #expect(try await EngineLibraryBackend(client: envC.client).library().items.count == 1)
    }

    @Test func forgettingTheDeviceStopsTheCopyAndTurnsItOff() async throws {
        let r = try await rig()
        defer { done(r) }
        let dir = try await r.recording(megabytes: 1000)
        let auto = r.auto()
        let (relay, there) = try await r.heldWayToB()
        defer { relay.stop() }
        auto.endpoint = { _ in there }
        auto.choose(r.macB.device_id)
        auto.recorded(dir)
        try await r.waitForCopy()
        let copy = try #require(r.links.busySessions.first)
        try r.a.forget(r.macB)
        #expect(auto.targetID == nil && auto.waiting == 0)
        #expect(!FileManager.default.fileExists(atPath: r.outbox.path))
        try await LinkFixtures.waitUntil("the copy ends", timeout: .seconds(5)) {
            r.links.busySessions.isEmpty
        }
        try await r.letGo(relay, afterStopping: copy)
        try await Task.sleep(for: .seconds(1))
        #expect(try await r.libraryB.library().items.isEmpty)
        _ = try await base.pair(r.a, r.b)
        #expect(r.auto().targetID == nil, "pairing again sends nothing by itself")
    }

    @Test func aCancelledCopyWaitsForTryAgain() async throws {
        let r = try await rig()
        defer { done(r) }
        let dir = try await r.recording(megabytes: 500)
        let auto = r.auto()
        let there = try base.endpoint(r.b)
        auto.endpoint = { _ in there }
        auto.choose(r.macB.device_id)
        auto.recorded(dir)
        try await r.waitForCopy()
        await r.links.busySessions.first?.cancel()
        try await LinkFixtures.waitUntil("held") { auto.holding }
        auto.resume()
        r.auto().resume()
        try await Task.sleep(for: .seconds(1))
        #expect(r.links.busySessions.isEmpty && auto.waiting == 1, "also after a launch")
        auto.retry()
        try await LinkFixtures.waitUntil("sent", timeout: .seconds(60)) { auto.waiting == 0 }
        #expect(try await r.libraryB.library().items.count == 1)
    }

    @Test func oneThatCannotBeSentLetsTheNextOneGo() async throws {
        let r = try await rig()
        defer { done(r) }
        let auto = r.auto()
        auto.choose(r.macB.device_id)
        auto.recorded(try await r.recording())
        let fm = FileManager.default
        let slot = try #require(fm.contentsOfDirectory(at: r.outbox, includingPropertiesForKeys: nil).first)
        let clone = try #require(fm.contentsOfDirectory(at: slot, includingPropertiesForKeys: nil).first)
        try fm.removeItem(at: clone.appendingPathComponent("tracks"))
        auto.recorded(try await r.recording())
        #expect(auto.waiting == 2)
        let there = try base.endpoint(r.b)
        auto.endpoint = { _ in there }
        try await LinkFixtures.waitUntil("the good one is sent", timeout: .seconds(20)) { auto.waiting == 1 }
        try await LinkFixtures.waitUntil("the other says why") { auto.problem != nil }
        #expect(try await r.libraryB.library().items.count == 1)
    }

    @Test func tryAgainEndsTheWaitAfterAFailure() async throws {
        let r = try await rig()
        defer { done(r) }
        let auto = r.auto(pause: .seconds(30))
        let there = try base.endpoint(r.b)
        var where_ = LinkEndpoint.hostPort("127.0.0.1", 1)
        auto.endpoint = { _ in where_ }
        auto.choose(r.macB.device_id)
        auto.recorded(try await r.recording())
        try await LinkFixtures.waitUntil("it failed", timeout: .seconds(20)) { auto.problem != nil }
        where_ = there
        auto.retry()
        try await LinkFixtures.waitUntil("sent", timeout: .seconds(20)) { auto.waiting == 0 }
    }

    @Test func aHalfMadeCopyIsClearedAtLaunch() throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let center = NotificationCenter()
        let a = base.device(env, center)
        defer { base.cleanUp(a, center) }
        let outbox = env.root.appendingPathComponent("outbox", isDirectory: true)
        let part = outbox.appendingPathComponent(".part-1/Half.sc", isDirectory: true)
        try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
        let auto = AutoSend(
            links: DeviceLinks(service: a), outbox: outbox,
            defaults: UserDefaults(suiteName: "auto-\(UUID().uuidString)")!)
        #expect(auto.waiting == 0)
        #expect(!FileManager.default.fileExists(atPath: part.path))
    }

    /// The app may end before the camera of a Screen + Camera recording is settled.
    @Test func aScreenAndCameraRecordingIsQueuedOnceItsCameraIsSettled() async throws {
        let r = try await rig()
        defer { done(r) }
        let first = r.auto()
        first.choose(r.macB.device_id)
        let dir = try await r.recording()
        first.recordedUnfinished(dir)
        first.isUnfinished = { _ in true }
        first.settle()
        try await Task.sleep(for: .milliseconds(300))
        #expect(first.waiting == 0)
        let relaunched = r.auto()
        relaunched.settle()
        try await LinkFixtures.waitUntil("queued") { relaunched.waiting == 1 }
        relaunched.settle()
        try await Task.sleep(for: .milliseconds(200))
        #expect(relaunched.waiting == 1)
    }

    /// iOS ends a continued task that looks stalled; the app in front needs no task.
    @Test func iOSEndingTheTaskStopsACopyOnlyInTheBackground() async throws {
        let r = try await rig()
        defer { done(r) }
        let system = ContinuedCopyTests.System()
        let links = DeviceLinks(
            service: r.a, continued: ContinuedCopy(starter: system.starter, linger: .zero))
        let dir = try await r.recording(megabytes: 1000)
        let s = try await links.connect(to: r.macB, endpoint: try base.endpoint(r.b))
        var front = true
        links.inFront = { front }
        async let copy: Void = s.send(project: URL(fileURLWithPath: dir), title: "Big")
        try await LinkFixtures.waitUntil("copying", timeout: .seconds(60)) { (s.workingFraction ?? 0) > 0.05 }
        system.expire?()
        try await Task.sleep(for: .milliseconds(200))
        #expect(s.isBusy)
        await s.cancel()
        await copy

        front = false
        async let again: Void = s.send(project: URL(fileURLWithPath: dir), title: "Big")
        try await LinkFixtures.waitUntil("copying again", timeout: .seconds(60)) {
            (s.workingFraction ?? 0) > 0.05
        }
        system.expire?()
        await again
        #expect(s.wasCancelled)
        links.release(s)
    }

    /// Cancelling closes the connection; the device's screen can still copy afterwards.
    @Test func aSessionWorksAgainAfterCancel() async throws {
        let r = try await rig()
        defer { done(r) }
        let dir = try await r.recording(megabytes: 500)
        let s = try await r.links.connect(to: r.macB, endpoint: try base.endpoint(r.b))
        async let copy: Void = s.send(project: URL(fileURLWithPath: dir), title: "Big")
        try await r.waitForCopy()
        await s.cancel()
        await copy
        #expect(s.wasCancelled)
        await s.send(project: URL(fileURLWithPath: dir), title: "Big")
        guard case .done = s.activity else {
            Issue.record("\(s.activity)")
            return
        }
        #expect(!s.wasCancelled)
        r.links.release(s)
    }

    @Test func closingTheSheetLetsEveryProjectFinish() async throws {
        let r = try await rig()
        defer { done(r) }
        let s = try await r.links.connect(to: r.macB, endpoint: try base.endpoint(r.b))
        let dirs = [try await r.recording(), try await r.recording()]
        await s.batch {
            for d in dirs {
                r.links.release(s)
                await s.send(project: URL(fileURLWithPath: d), title: "One")
            }
        }
        #expect(try await r.libraryB.library().items.count == 2)
        #expect(r.links.sessions.isEmpty)
    }
}
