import Foundation
import SCLink
import SCLinkProtocol
import Testing
import UIKit

@testable import SimpleCapture

/// ADR-076 on the phone: two devices in one process over 127.0.0.1 (no Bonjour, trap 22). A
/// shows a code, B types it (B listens in pairing mode); after that one pairing each can connect
/// to the other: A fetches B's project and video and sends a video; B fetches from A.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct DeviceLinksTests {
    private func device(_ env: EngineTestEnvironment, _ center: NotificationCenter) -> LinkService {
        var options = LinkService.Options.loopback(port: 0)
        options.keyAccount = "link-key-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: "links-\(UUID().uuidString)")!
        let s = LinkService(
            paths: env.paths, backend: EngineLibraryBackend(client: env.client),
            activity: FixedProjectActivity(),
            options: options, defaults: defaults, setIdleTimerDisabled: { _ in })
        s.start(center: center)
        return s
    }

    private func cleanUp(_ s: LinkService, _ center: NotificationCenter) {
        s.stop(center: center)
        for m in s.macs { if let id = m.device_id { try? s.peerKey(id).delete() } }
        try? LinkKeyStore(account: s.options.keyAccount).delete()
    }

    private func endpoint(_ s: LinkService) throws -> LinkEndpoint {
        .hostPort("127.0.0.1", try #require(s.port))
    }

    @Test func showingACodePairsBothWaysAndEachSideCopies() async throws {
        let envA = try EngineTestEnvironment()
        let envB = try EngineTestEnvironment()
        defer {
            envA.remove()
            envB.remove()
        }
        let demoB = URL(fileURLWithPath: try await envB.makeDemo(seconds: 2))
        let center = NotificationCenter()
        let a = device(envA, center)
        let b = device(envB, center)
        defer {
            cleanUp(a, center)
            cleanUp(b, center)
        }
        let linksA = DeviceLinks(service: a)
        linksA.pairingEndpoints = { [b] in b.port.map { [.hostPort("127.0.0.1", $0)] } ?? [] }

        // A shows a code; B types it (dashes and lower case are fine).
        linksA.showCode()
        guard case .waiting(let code, _) = linksA.showing, let typed = code.typed else {
            Issue.record("A shows a typed code")
            return
        }
        #expect(code.isShort)
        try b.pair(codeText: typed.lowercased())
        await b.settle()
        try await LinkFixtures.waitUntil("A paired") {
            if case .paired = linksA.showing { true } else { false }
        }
        try await LinkFixtures.waitUntil("B saved A") { b.macs.contains { $0.bothWays } && !b.isPairing }
        let macB = try #require(a.macs.first)
        let macA = try #require(b.macs.first)
        #expect(macB.bothWays && macA.bothWays)
        #expect(macB.mac_id == String(b.ownIdentity.deviceID.prefix(8)))
        #expect(!macA.isMac && macA.symbol == "iphone" || macA.symbol == "ipad")

        // A connects to B: fetch B's project and a video, send a video.
        await b.settle()
        let video = envB.paths.projects.appendingPathComponent("Exports/On B.mp4")
        try FileManager.default.createDirectory(
            at: video.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<4000).map { UInt8($0 % 199) }).write(to: video)
        let session = try await linksA.connect(to: macB, endpoint: try endpoint(b))
        await session.reload()
        #expect(session.projects.map(\.name) == [demoB.lastPathComponent])
        #expect(session.exports.map(\.id) == ["On B.mp4"])
        await session.get(try #require(session.projects.first))
        #expect(session.activity == .done("\u{201C}Export Proof\u{201D} is in your Library."))
        #expect(
            try await EngineLibraryBackend(client: envA.client).library().items.map(\.title) == [
                "Export Proof"
            ])
        await session.get(try #require(session.exports.first))
        #expect(a.exportsFolder.items().map(\.name) == ["On B.mp4"])
        let fromA = envA.paths.tmp.appendingPathComponent("From A.mp4")
        try Data((0..<3000).map { UInt8($0 % 7) }).write(to: fromA)
        await session.send(video: fromA)
        #expect(b.exportsFolder.items().map(\.name).contains("From A.mp4"))
        await session.close()

        // B connects to A with the key A handed over (A lets devices copy with it).
        a.setEnabled(true)
        await a.settle()
        let back = try await DeviceLinks(service: b).connect(to: macA, endpoint: try endpoint(a))
        await back.reload()
        #expect(back.projects.map(\.title) == ["Export Proof"])
        await back.close()
    }

    @Test func aWrongTypedCodeDoesNotPair() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let center = NotificationCenter()
        let b = device(env, center)
        defer { cleanUp(b, center) }
        let other = try PairingCode.generate(shownBy: "0a1b2c3d", name: "Somebody")
        try b.pair(codeText: try #require(other.typed))
        await b.settle()
        let wrong = try PairingCode.generate(shownBy: "0a1b2c3d", name: "Somebody")
        var options = DeviceLinks.clientOptions
        options.identity = SCLink.DeviceInfo(
            deviceID: String(repeating: "ab", count: 16), deviceName: "Mallory", model: "iPhone", app: "x")
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.pair(
                at: try endpoint(b), code: wrong, ownIdentity: options.identity,
                ownKey: LinkKeyStore.makeKey(),
                options: options
            ) { _ in }
        }
        #expect(b.macs.isEmpty)
    }
}

@Suite struct LinkErrorWordingTests {
    @Test func linkErrorsSayWhatHappenedAndWhatToDo() {
        let bye = PeerSession.describe(LinkClientError.peerBye(.background))
        #expect(bye.contains("left simple-capture") && bye.contains("Try again"))
        #expect(PeerSession.describe(LinkClientError.transport(.timeout)).contains("connection"))
        #expect(PeerSession.describe(LinkClientError.remote(.busy, "")).contains("busy"))
        let space = PeerSession.describe(
            LinkClientError.insufficientSpace(needed: 2_000_000_000, available: 1_000))
        #expect(space.contains("enough space"))
        // Never the system's "The operation couldn't be completed (SCLink.LinkClientError …)".
        for e: LinkClientError in [
            .transport(.closed), .shaMismatch(path: "a", expected: "b", actual: "c"), .protocolViolation("x"),
            .remote(.internal, ""),
        ] {
            #expect(!PeerSession.describe(e).contains("LinkClientError"))
        }
    }
}
