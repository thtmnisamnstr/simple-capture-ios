import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// Desktop ADR-091 on the phone: what another device copies with this one shows its bytes, pace
/// and time left, once per transfer, and leaves when it ends; captures have their own screen.
struct ServedProgressTests {
    static let mac = ConnectedPeer(
        role: "mac", app: "simple-capture 1", deviceID: "c0ffee", deviceName: "Ada’s Mac")

    static func transfer(
        _ id: String, _ direction: ServedTransfer.Direction = .receiving, kind: PushKind = .project,
        name: String = "2026-12-01 09.30.00 Walk.sc", peer: ConnectedPeer? = mac, done: Int64, total: Int64
    ) -> ServedTransfer {
        ServedTransfer(
            id: id, direction: direction, kind: kind, name: name, peer: peer, doneBytes: done,
            totalBytes: total)
    }

    @Test func theLineSaysWhoWhatHowMuchAndHowLongInTheMacsWords() {
        var p = ServedProgress(
            id: "push:t", direction: .receiving, kind: .project, title: "Walk", from: "Ada’s Mac",
            doneBytes: 120_000_000, totalBytes: 1_200_000_000, bytesPerSecond: 10_000_000)
        #expect(p.text == "Receiving “Walk” from Ada’s Mac · 120 MB of 1.2 GB · About 2 minutes left")
        p.direction = .sending
        p.from = "ada’s iPad"
        p.bytesPerSecond = 0
        #expect(
            p.text == "Ada’s iPad is copying “Walk” · 120 MB of 1.2 GB", "no time while the pace is unknown")
        p.from = nil
        #expect(p.text.hasPrefix("Another device is copying"))
        #expect(ServedProgress.etaText(done: 0, total: 10, bytesPerSecond: 1) == "Less than a minute left")
        #expect(ServedProgress.etaText(done: 0, total: 61, bytesPerSecond: 1) == "About 2 minutes left")
        #expect(ServedProgress.etaText(done: 0, total: 60, bytesPerSecond: 1) == "About 1 minute left")
        #expect(ServedProgress.etaText(done: 0, total: 7200, bytesPerSecond: 1) == "About 2 hours left")
        #expect(ServedProgress.etaText(done: 10, total: 10, bytesPerSecond: 1) == nil)
    }

    @Test func oneEntryPerTransferWithItsPaceAndCapturesLeftOut() {
        var list = ServedProgressList()
        let start = ContinuousClock.now
        let shown = list.progress(Self.transfer("push:a", done: 400, total: 1000), title: "Walk", at: start)
        #expect(shown)
        #expect(list.items.first?.bytesPerSecond == 0, "no pace from one sample")
        list.progress(Self.transfer("push:a", done: 600, total: 1000), title: "Walk", at: start + .seconds(2))
        list.progress(
            Self.transfer("export:Clip.mp4", .sending, kind: .export, name: "Clip.mp4", done: 0, total: 50),
            title: "Clip.mp4", at: start)
        #expect(list.items.map(\.id) == ["push:a", "export:Clip.mp4"])
        let a = list.items[0]
        #expect(
            a.doneBytes == 600 && a.bytesPerSecond == 100, "bytes already there at the start do not count")
        #expect(a.fraction == 0.6)
        #expect(list.receiving?.id == "push:a")
        let capture = list.progress(
            Self.transfer("project:cap-5eed", .sending, done: 1, total: 2), title: "x")
        #expect(!capture)
        #expect(list.items.count == 2)
        list.ended("push:a")
        #expect(list.receiving == nil && list.items.map(\.id) == ["export:Clip.mp4"])
    }
}

/// The service and the banner model follow the server's events.
@MainActor
@Suite(.serialized)
struct ServedProgressServiceTests {
    @Test func progressEventsReachTheStatusTheBannerAndTheActivityModel() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        var options = LinkService.Options.loopback(port: 0)
        options.keyAccount = "link-key-test-\(UUID().uuidString)"
        let service = LinkService(
            paths: env.paths, backend: EngineLibraryBackend(client: env.client),
            activity: FixedProjectActivity(),
            options: options, defaults: UserDefaults(suiteName: "served-\(UUID().uuidString)")!,
            setIdleTimerDisabled: { _ in })
        defer { try? LinkKeyStore(account: options.keyAccount).delete() }
        let links = DeviceLinks(service: service)
        var changes = 0
        service.onServedChange = { changes += 1 }

        service.servedProgress(ServedProgressTests.transfer("push:t1", done: 0, total: 2_000_000))
        service.servedProgress(ServedProgressTests.transfer("push:t1", done: 1_000_000, total: 2_000_000))
        #expect(service.served.items.count == 1, "one entry per id")
        let item = try #require(service.served.items.first)
        #expect(item.title == "Walk" && item.from == "Ada’s Mac" && item.fraction == 0.5)
        #expect(links.copyNow?.text.hasPrefix("Receiving “Walk” from Ada’s Mac · 1 MB of 2 MB") == true)
        #expect(links.copyNow?.fraction == 0.5)
        #expect(changes == 2)

        service.servedProgress(
            ServedProgressTests.transfer("project:cap-5eed5eed", .sending, done: 1, total: 9))
        #expect(service.served.items.count == 1, "a capture has its own screen")

        service.servedEnded(
            ServedProgressTests.transfer("push:t1", done: 2_000_000, total: 2_000_000), completed: true)
        #expect(service.served.items.isEmpty && links.copyNow == nil)
        #expect(service.log.contains("progress receiving project"))
        #expect(service.log.contains("ended receiving project completed"))
    }
}
