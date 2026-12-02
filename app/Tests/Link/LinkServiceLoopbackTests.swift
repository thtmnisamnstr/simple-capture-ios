import Foundation
import SCLink
import SCLinkProtocol
import Testing
import UIKit

@testable import SimpleCapture

/// docs/PLAN.md M9.4: a `LinkClient` in the test process pairs with the app's link service over
/// 127.0.0.1 (no Bonjour, trap 22) using a fixed secret, lists, pulls the demo project made by the
/// REAL engine, compares the bytes, reports `done`, and gets `bye{background}` when the app
/// resigns active. The Mac app (desktop D6) does not exist yet: this loopback client stands in
/// for it.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct LinkServiceLoopbackTests {
    static let code = try! PairingCode(
        secret: Data((0..<32).map { UInt8($0 &* 5 &+ 1) }), macID: "0a1b2c3d", macName: "Test Mac")
    static let clientOptions = LinkClient.Options(app: "simple-capture-tests", connectTimeout: .seconds(5))

    final class IdleTimer {
        var values: [Bool] = []
    }

    private func makeService(_ env: EngineTestEnvironment, idle: IdleTimer, center: NotificationCenter)
        -> LinkService
    {
        var options = LinkService.Options.loopback(port: 0)
        options.keyAccount = "link-key-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: "link-test-\(UUID().uuidString)")!
        let service = LinkService(
            paths: env.paths, backend: EngineLibraryBackend(client: env.client),
            activity: FixedProjectActivity(),
            options: options, defaults: defaults, setIdleTimerDisabled: { idle.values.append($0) })
        service.start(center: center)
        return service
    }

    private func endpoint(_ service: LinkService) throws -> LinkEndpoint {
        .hostPort("127.0.0.1", try #require(service.port))
    }

    @Test func aMacPairsListsPullsTheDemoAndIsToldWhenTheAppLeaves() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let demoDir = URL(fileURLWithPath: try await env.makeDemo(seconds: 2))
        let idle = IdleTimer()
        let center = NotificationCenter()
        let service = makeService(env, idle: idle, center: center)
        defer {
            service.stop(center: center)
            try? LinkKeyStore(account: service.options.keyAccount).delete()
        }
        #expect(service.status == .off)
        #expect(service.port == nil, "nothing listens before Copy to Mac is on")

        // Pairing (G.5 steps 2 to 4) with the fixed secret.
        #expect(throws: (any Error).self) { try service.pair(codeText: "not a code") }
        try service.pair(codeText: Self.code.text)
        await service.settle()
        #expect(service.enabled)
        #expect(service.status == .pairing(macName: "Test Mac"))
        let paired = try await LinkClient.pair(
            at: try endpoint(service), code: Self.code, options: Self.clientOptions
        ) {
            _ in
        }
        #expect(paired.key.count == 32)
        try await LinkFixtures.waitUntil("normal mode") {
            service.macs.map(\.mac_name) == ["Test Mac"] && service.status == .listening
                && service.port != nil
        }
        #expect(!service.isPairing)
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.pair(
                at: try endpoint(service), code: Self.code, options: Self.clientOptions
            ) { _ in }
        }

        // List and pull.
        let client = try await LinkClient.connect(
            to: try endpoint(service), key: paired.key, options: Self.clientOptions)
        try await LinkFixtures.waitUntil("connected") { service.connected }
        #expect(idle.values.last == true, "the screen stays awake while a Mac is connected")
        let projects = try await client.list()
        let demo = try #require(projects.first)
        #expect(projects.count == 1)
        #expect(demo.title == "Export Proof")
        #expect(demo.state == .ready)
        #expect(demo.name == demoDir.lastPathComponent)
        #expect(demo.id == LibraryProjectProvider.projectID(demoDir))

        let part = env.paths.tmp.appendingPathComponent("incoming/\(demo.id).part", isDirectory: true)
        try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
        let manifest = try await client.pull(project: demo.id, into: part)
        #expect(manifest.files.last?.path == "project.json")
        #expect(manifest.files.first?.path.hasPrefix("tracks/") == true)
        #expect(!manifest.files.contains { $0.path.hasPrefix("thumbs/") || $0.path.hasPrefix(".") })
        #expect(manifest.files.count >= 3)
        for f in manifest.files {
            let pulled = try Data(contentsOf: part.appendingPathComponent(f.path))
            let original = try Data(contentsOf: demoDir.appendingPathComponent(f.path))
            #expect(pulled == original, "\(f.path) arrives byte for byte")
        }
        #expect(try await client.list().first?.rev == manifest.rev, "hashed now, so list carries the rev")

        let poster = env.paths.tmp.appendingPathComponent("poster.jpg")
        try await client.get(
            project: demo.id, rev: manifest.rev, path: LinkConstants.posterPath, to: poster,
            expectedSHA256: try await client.list().first?.poster?.sha256)
        let info = try #require(LinkFixtures.imageInfo(try Data(contentsOf: poster)))
        #expect(info.type == "public.jpeg" && info.width <= 480)

        try await client.done(project: demo.id, rev: manifest.rev)
        #expect(OnMacMarker.read(demoDir)?.rev == manifest.rev)
        let library = try await EngineLibraryBackend(client: env.client).library()
        #expect(library.items.first?.on_mac == true, "the Library shows On your Mac")
        try await LinkFixtures.waitUntil("copied status") { service.status == .copied(title: "Export Proof") }

        // D.6: resigning active says bye{background} and stops listening.
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        do {
            try await client.ping()
            Issue.record("the phone should have said bye")
        } catch LinkClientError.peerBye(let reason) {
            #expect(reason == .background)
        }
        await client.close(reason: nil)
        await service.settle()
        #expect(service.port == nil)
        #expect(service.status == .paused)
        try await LinkFixtures.waitUntil("screen may sleep") { idle.values.last == false }

        // Active again: the listener comes back and the same key still works.
        center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        await service.settle()
        let again = try await LinkClient.connect(
            to: try endpoint(service), key: paired.key, options: Self.clientOptions)
        #expect(try await again.list().count == 1)
        await again.close()

        // Forget All Macs replaces the key: the old one no longer connects.
        try service.forgetAllMacs()
        await service.settle()
        #expect(service.macs.isEmpty)
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.connect(
                to: try endpoint(service), key: paired.key, options: Self.clientOptions)
        }

        // Turning Copy to Mac off stops listening.
        service.setEnabled(false)
        await service.settle()
        #expect(service.port == nil && service.status == .off)
    }

    @Test func aProjectOpenInTheEditorIsBusy() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let demoDir = try await env.makeDemo(seconds: 1)
        let provider = LibraryProjectProvider(
            backend: EngineLibraryBackend(client: env.client),
            activity: FixedProjectActivity(dirs: [demoDir]),
            cache: LinkHashCache(url: nil))
        let list = try await provider.projects()
        #expect(list.map(\.state) == [.busy])
        #expect(list.first?.rev == nil)
    }
}
