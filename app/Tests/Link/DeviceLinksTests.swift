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
    /// A device on `env`. `usesPairKeys: false` plays the build before desktop ADR-091; the
    /// same `keyAccount` and `defaults` on the same `env` play that device after an update.
    func device(
        _ env: EngineTestEnvironment, _ center: NotificationCenter, usesPairKeys: Bool = true,
        keyAccount: String = "link-key-test-\(UUID().uuidString)",
        defaults: UserDefaults = UserDefaults(suiteName: "links-\(UUID().uuidString)")!
    ) -> LinkService {
        var options = LinkService.Options.loopback(port: 0)
        options.keyAccount = keyAccount
        options.usesPairKeys = usesPairKeys
        let s = LinkService(
            paths: env.paths, backend: EngineLibraryBackend(client: env.client),
            activity: FixedProjectActivity(),
            options: options, defaults: defaults, setIdleTimerDisabled: { _ in })
        s.start(center: center)
        return s
    }

    func cleanUp(_ s: LinkService, _ center: NotificationCenter) {
        s.stop(center: center)
        for m in s.macs { if let id = m.device_id { try? s.peerKey(id).delete() } }
        try? LinkKeyStore(account: s.options.keyAccount).delete()
    }

    func endpoint(_ s: LinkService) throws -> LinkEndpoint {
        .hostPort("127.0.0.1", try #require(s.port))
    }

    /// A shows a code and B types it; returns A's links and each side's record of the other.
    func pair(_ a: LinkService, _ b: LinkService) async throws -> (
        links: DeviceLinks, macB: PairedMac, macA: PairedMac
    ) {
        let linksA = DeviceLinks(service: a)
        linksA.pairingEndpoints = { [b] in b.port.map { [.hostPort("127.0.0.1", $0)] } ?? [] }
        linksA.showCode()
        guard case .waiting(let code, _) = linksA.showing, let typed = code.typed else {
            Issue.record("A shows a typed code")
            throw LinkTestTimeout(what: "code")
        }
        try b.pair(codeText: typed)
        await b.settle()
        try await LinkFixtures.waitUntil("A paired") {
            if case .paired = linksA.showing { true } else { false }
        }
        let idA = a.ownIdentity.deviceID
        let idB = b.ownIdentity.deviceID
        try await LinkFixtures.waitUntil("B saved A") {
            b.macs.contains { $0.device_id == idA } && !b.isPairing && b.port != nil
        }
        await a.settle()
        await b.settle()
        return (
            linksA, try #require(a.macs.first { $0.device_id == idB }),
            try #require(b.macs.first { $0.device_id == idA })
        )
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
        // Desktop ADR-091: both have pair keys, so they made one key for this pair and kept it.
        let keyID = try #require(macB.key_id)
        #expect(macA.key_id == keyID && !macA.usesLinkKey && !macB.usesLinkKey)
        #expect(try a.peerKey(b.ownIdentity.deviceID).read() == b.peerKey(a.ownIdentity.deviceID).read())
        #expect(try a.peerKey(b.ownIdentity.deviceID).read() != b.ownKey(), "no link key was handed over")
        #expect(b.serverKeys().pairKeys.map(\.id) == [keyID] && !b.serverKeys().acceptsLinkKey)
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
        // An id is part of a path here, so one that could leave the folder is refused.
        var odd = try #require(session.projects.first)
        odd.id = "../../\(odd.id)"
        #expect(await session.get(odd) == nil)
        #expect(session.activity == .failed(PeerSession.describe(LinkClientError.badPath(odd.id))))
        #expect(
            !FileManager.default.fileExists(
                atPath: envA.paths.projects.appendingPathComponent(
                    ".sc-incoming/from-peer/\(odd.id).part"
                ).standardizedFileURL.path))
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

        // B accepts no link key: nobody paired with it the earlier way.
        var raw = DeviceLinks.clientOptions
        raw.identity = a.ownIdentity
        let bKey = try b.ownKey()
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.connect(to: try endpoint(b), key: bKey, options: raw)
        }
    }

    /// The owner's rule (cross-version compatibility): a phone of the build before pair keys
    /// pairs with this one the ADR-076 way, and they copy both ways with the link keys. After
    /// the older one updates, the same pairing (no `key_id`) keeps working, both ways.
    @Test func anOlderPhonePairsTheEarlierWayAndKeepsWorkingAfterItUpdates() async throws {
        let envA = try EngineTestEnvironment()
        let envB = try EngineTestEnvironment()
        defer {
            envA.remove()
            envB.remove()
        }
        _ = try await envB.makeDemo(seconds: 1)
        let center = NotificationCenter()
        let keyAccount = "link-key-test-\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: "links-\(UUID().uuidString)")!
        let older = device(envA, center, usesPairKeys: false, keyAccount: keyAccount, defaults: defaultsA)
        let b = device(envB, center)
        defer { cleanUp(b, center) }
        let (linksA, macB, macA) = try await pair(older, b)
        #expect(macB.key_id == nil && macA.key_id == nil && macA.usesLinkKey)
        #expect(try older.peerKey(b.ownIdentity.deviceID).read() == b.ownKey(), "A keeps B's link key")
        #expect(b.serverKeys().acceptsLinkKey && b.serverKeys().pairKeys.isEmpty)
        let session = try await linksA.connect(to: macB, endpoint: try endpoint(b))
        await session.reload()
        #expect(session.projects.map(\.title) == ["Export Proof"])
        let theirs = try #require(session.projects.first)
        let gotten = try #require(await session.get(theirs))
        let edited = try await EngineLibraryBackend(client: envA.client).rename(
            name: URL(fileURLWithPath: gotten).lastPathComponent, title: "Changed on the older one")
        await session.send(project: URL(fileURLWithPath: edited), title: "Changed on the older one")
        #expect(
            try await EngineLibraryBackend(client: envB.client).library().items.map(\.title).sorted()
                == ["Changed on the older one", "Export Proof"])
        await session.close()
        older.setEnabled(true)
        await older.settle()
        let back = try await DeviceLinks(service: b).connect(to: macA, endpoint: try endpoint(older))
        await back.reload()
        await back.close()
        older.stop(center: center)

        // A updates: the same peers.json (no key_id) and Keychain items, read by this build.
        let updated = device(envA, center, keyAccount: keyAccount, defaults: defaultsA)
        defer { cleanUp(updated, center) }
        #expect(updated.macs.map(\.device_id) == older.macs.map(\.device_id))
        #expect(updated.macs.first?.key_id == nil && updated.macs.first?.usesLinkKey == true)
        #expect(updated.serverKeys().acceptsLinkKey)
        await updated.settle()
        let again = try await DeviceLinks(service: updated).connect(to: macB, endpoint: try endpoint(b))
        await again.reload()
        #expect(again.projects.map(\.title).sorted() == ["Changed on the older one", "Export Proof"])
        await again.close()
        let backAgain = try await DeviceLinks(service: b).connect(to: macA, endpoint: try endpoint(updated))
        await backAgain.reload()
        await backAgain.close()
    }

    /// Desktop ADR-091: a project is sent with the hashes the cache already has (no file read to
    /// hash it); a cached hash gone stale (same size and time, other bytes) is refused by the
    /// other device, and the send goes once more reading every file.
    @Test func aProjectIsSentWithCachedHashesAndAStaleOneIsSentAgain() async throws {
        let envA = try EngineTestEnvironment()
        let envB = try EngineTestEnvironment()
        defer {
            envA.remove()
            envB.remove()
        }
        let demoA = URL(fileURLWithPath: try await envA.makeDemo(seconds: 2))
        let center = NotificationCenter()
        let a = device(envA, center)
        let b = device(envB, center)
        defer {
            cleanUp(a, center)
            cleanUp(b, center)
        }
        let (linksA, macB, _) = try await pair(a, b)

        // Whole seconds, so a time set back is exactly the time the cache keyed on.
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let files = try #require(FileManager.default.enumerator(at: demoA, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { !$0.hasDirectoryPath }
        for f in files {
            try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: f.path)
        }
        #expect(await a.provider.warm() == 1)
        let hashed = await a.hashCache.hashedFiles
        #expect(hashed > 0)

        let session = try await linksA.connect(to: macB, endpoint: try endpoint(b))
        await session.send(project: demoA, title: "Export Proof")
        #expect(session.activity == .done("Sent \u{201C}Export Proof\u{201D} to \(macB.mac_name)."))
        #expect(await a.hashCache.hashedFiles == hashed, "every hash came from the cache")
        #expect(try await EngineLibraryBackend(client: envB.client).library().items.count == 1)

        // Other bytes under the same size and time: the cached hash is stale.
        func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        let track = try #require(files.filter { $0.path.contains("/tracks/") }.max { size($0) < size($1) })
        var bytes = try Data(contentsOf: track)
        bytes[bytes.count / 2] ^= 0xFF
        try bytes.write(to: track)
        try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: track.path)
        let rel = String(
            track.resolvingSymlinksInPath().path.dropFirst(demoA.resolvingSymlinksInPath().path.count + 1))
        let staleKey = LinkHashCache.Key(
            path: "\(demoA.lastPathComponent)/\(rel)", size: Int64(bytes.count),
            mtime_ns: LinkHashCache.mtimeNs(when))
        #expect(await a.hashCache.cached(staleKey) != nil, "the cache still has the old hash")

        await session.send(project: demoA, title: "Export Proof")
        #expect(session.activity == .done("Sent \u{201C}Export Proof\u{201D} to \(macB.mac_name)."))
        #expect(await a.hashCache.cached(staleKey) == nil, "the project's cached hashes were dropped")
        let landed = try await EngineLibraryBackend(client: envB.client).library().items
        #expect(landed.count == 2, "the changed project landed as a copy")
        let copies = landed.map { URL(fileURLWithPath: $0.dir).appendingPathComponent(rel) }
        #expect(try copies.contains { try Data(contentsOf: $0) == bytes }, "the new bytes arrived")
        await session.close()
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

    /// Desktop ADR-096: A copies B's project, edits it and sends it back, twice; then B changes
    /// its project and A's next version lands beside it. Nothing is sent to a device that can't.
    @Test func anEditedCopyGoesBackInPlaceOfTheOriginal() async throws {
        let envA = try EngineTestEnvironment()
        let envB = try EngineTestEnvironment()
        defer {
            envA.remove()
            envB.remove()
        }
        _ = try await envB.makeDemo(seconds: 1)
        let center = NotificationCenter()
        let a = device(envA, center)
        let b = device(envB, center)
        defer {
            cleanUp(a, center)
            cleanUp(b, center)
        }
        let libraryA = EngineLibraryBackend(client: envA.client)
        let libraryB = EngineLibraryBackend(client: envB.client)
        let (linksA, macB, _) = try await pair(a, b)
        let session = try await linksA.connect(to: macB, endpoint: try endpoint(b))
        #expect(session.features.contains(LinkFeature.sendBack))
        await session.reload()
        await session.get(try #require(session.projects.first))

        func edit(_ title: String) async throws -> URL {
            let item = try #require(try await libraryA.library().items.first)
            return URL(fileURLWithPath: try await libraryA.rename(name: item.folderName, title: title))
        }
        var dir = try await edit("First edit")
        let origin = try #require(CopyOrigin(of: dir))
        #expect(origin.deviceID == b.ownIdentity.deviceID)

        let features = session.features
        session.features = features.filter { $0 != LinkFeature.sendBack }
        await session.sendBack(project: dir, title: "First edit", to: origin)
        guard case .failed(let why) = session.activity else {
            Issue.record("an earlier version can't replace")
            return
        }
        #expect(why.contains("earlier simple-capture"))
        #expect(try await libraryB.library().items.map(\.title) == ["Export Proof"])
        session.features = features

        await session.sendBack(project: dir, title: "First edit", to: origin)
        guard case .done(let done) = session.activity else {
            Issue.record("\(session.activity)")
            return
        }
        #expect(done.contains("Recently Deleted"))
        #expect(try await libraryB.library().items.map(\.title) == ["First edit"])
        #expect(try await libraryB.deleted().map(\.summary.title) == ["Export Proof"])

        dir = try await edit("Second edit")
        await session.sendBack(project: dir, title: "Second edit", to: origin)
        #expect(try await libraryB.library().items.map(\.title) == ["Second edit"])

        let there = try #require(try await libraryB.library().items.first)
        _ = try await libraryB.rename(name: there.folderName, title: "Changed on B")
        dir = try await edit("Third edit")
        await session.sendBack(project: dir, title: "Third edit", to: origin)
        guard case .done(let copied) = session.activity else {
            Issue.record("\(session.activity)")
            return
        }
        #expect(copied.contains("as a copy"))
        #expect(
            Set(try await libraryB.library().items.map(\.title)) == ["Changed on B", "Third edit"])
        await session.close()
    }

    /// ADR-091: a new recording waits as it was recorded until the chosen device is there, and
    /// one deleted meanwhile is not sent.
    @Test func newRecordingsGoToTheChosenDevice() async throws {
        let envA = try EngineTestEnvironment()
        let envB = try EngineTestEnvironment()
        defer {
            envA.remove()
            envB.remove()
        }
        let center = NotificationCenter()
        let a = device(envA, center)
        let b = device(envB, center)
        defer {
            cleanUp(a, center)
            cleanUp(b, center)
        }
        let libraryA = EngineLibraryBackend(client: envA.client)
        let libraryB = EngineLibraryBackend(client: envB.client)
        let (linksA, macB, _) = try await pair(a, b)
        let defaults = UserDefaults(suiteName: "auto-\(UUID().uuidString)")!
        let outbox = envA.root.appendingPathComponent("outbox", isDirectory: true)
        func make() -> AutoSend {
            AutoSend(links: linksA, outbox: outbox, defaults: defaults, pause: .milliseconds(20))
        }

        _ = try await envA.makeDemo(seconds: 1)
        let first = try #require(try await libraryA.library().items.first)
        let auto = make()
        auto.recorded(first.dir)
        #expect(auto.waiting == 0, "off until a device is chosen")

        auto.choose(macB.device_id)
        auto.recorded(first.dir)
        #expect(auto.waiting == 1)
        _ = try await libraryA.rename(name: first.folderName, title: "Edited after recording")
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await libraryB.library().items.isEmpty, "the device is not nearby")

        let where_ = try endpoint(b)
        let relaunched = make()
        #expect(relaunched.targetID == macB.device_id && relaunched.waiting == 1)
        auto.endpoint = { _ in where_ }
        try await LinkFixtures.waitUntil("the recording is sent", timeout: .seconds(20)) { auto.waiting == 0 }
        #expect(try await libraryB.library().items.map(\.title) == ["Export Proof"], "as recorded")
        #expect(auto.problem == nil)

        auto.endpoint = nil
        let kept = try #require(try await libraryA.library().items.first)
        auto.recorded(kept.dir)
        try await libraryA.trash(name: kept.folderName)
        auto.libraryChanged()
        try await LinkFixtures.waitUntil("the deleted recording is dropped", timeout: .seconds(20)) {
            auto.waiting == 0
        }
        #expect(try await libraryB.library().items.count == 1)
        auto.choose(nil)
        #expect(auto.target == nil && !FileManager.default.fileExists(atPath: outbox.path))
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
