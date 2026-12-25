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

    private func makeService(
        _ env: EngineTestEnvironment, idle: IdleTimer, center: NotificationCenter,
        capture: MacCaptureEnvironment? = nil
    )
        -> LinkService
    {
        var options = LinkService.Options.loopback(port: 0)
        options.keyAccount = "link-key-test-\(UUID().uuidString)"
        options.backgroundGrace = .milliseconds(300)
        let defaults = UserDefaults(suiteName: "link-test-\(UUID().uuidString)")!
        let service = LinkService(
            paths: env.paths, backend: EngineLibraryBackend(client: env.client),
            activity: FixedProjectActivity(),
            options: options, defaults: defaults, setIdleTimerDisabled: { idle.values.append($0) },
            captureEnvironment: capture)
        service.start(center: center)
        return service
    }

    /// Synthetic sources and a fake audio session for "Record for this Mac".
    private static func captureEnvironment() -> MacCaptureEnvironment {
        MacCaptureEnvironment(
            makeSource: { MacCaptureEnvironment.syntheticSource(camera: $0 != nil, microphone: $1) },
            audioSession: FakeAudioSession(), recorderEnvironment: RecorderTests.quietEnvironment(),
            device: CaptureDevice(name: "Test iPhone", model: "iPhone17,1", id: "phone-1"))
    }

    /// The Mac's identity in `hello`, as the Mac's helper sends it (ADR-076).
    static let mac = SCLink.DeviceInfo(
        deviceID: "c0ffee00c0ffee00", deviceName: "Test Mac", model: "Mac15,3", app: "simple-capture-tests",
        role: "mac")
    static let macOptions = LinkClient.Options(
        app: "simple-capture-tests", connectTimeout: .seconds(5), identity: mac)

    /// Pairs the service with the test client and returns the link key.
    private func pairedKey(_ service: LinkService) async throws -> Data {
        try service.pair(codeText: Self.code.text)
        await service.settle()
        let paired = try await LinkClient.pair(
            at: try endpoint(service), code: Self.code, options: Self.clientOptions
        ) { _ in }
        try await LinkFixtures.waitUntil("normal mode") {
            service.status == .listening && service.port != nil
        }
        return paired.key
    }

    /// Desktop ADR-086 / iOS ADR-071: a real `LinkClient` as the Mac's helper finds the phone in
    /// "Record for this Mac" (TXT `cap`, features `capture` and `clock`), times pings, arms,
    /// syncs, starts, pauses, resumes and stops a microphone capture, then pulls
    /// `cap-<session>` with the ordinary pull and says `done`.
    @Test func aMacRecordsWithThePhoneAndPullsTheCapture() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let center = NotificationCenter()
        let service = makeService(env, idle: IdleTimer(), center: center, capture: Self.captureEnvironment())
        defer {
            service.stop(center: center)
            try? LinkKeyStore(account: service.options.keyAccount).delete()
        }
        let key = try await pairedKey(service)
        #expect(await service.advertisedTXT()?["cap"] == nil)
        await service.capture.enter(
            CaptureOfferRoles(mic: true, camera: nil), macID: Self.mac.deviceID, macName: "Test Mac")
        #expect(await service.advertisedTXT()?["cap"] == "m")

        let client = try await LinkClient.connect(
            to: try endpoint(service), key: key, options: Self.macOptions)
        defer { Task { await client.close() } }
        let features = await client.peer.features
        #expect(features.contains(LinkFeature.capture) && features.contains(LinkFeature.clock))
        let hello = try await client.capHello()
        #expect(hello.mic && hello.camera == nil && hello.state == .connected)

        // Desktop ADR-088: the Mac's preview bubble asks for the camera's small picture.
        #expect(features.contains(LinkFeature.capturePreview))
        do {
            _ = try await client.capPreview()
            Issue.record("no picture yet")
        } catch LinkClientError.remote(let code, _) {
            #expect(code == .notReady)
        }
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        service.capture.previewFrames.put(jpeg: jpeg, width: 320, height: 180)
        let first = try await client.capPreview()
        #expect(first.jpeg == jpeg && first.width == 320 && first.height == 180 && first.mirrored != true)
        service.capture.previewFrames.put(jpeg: jpeg, width: 320, height: 180)
        let next = try await client.capPreview(sinceSeq: first.seq)
        #expect(next.seq > first.seq)

        let session = "5eed5eed5eed5eed"
        let tracks = try await client.capArm(
            session: session, mic: true, camera: nil, title: "Talk", macProjectID: "m-1")
        #expect(tracks.map(\.kind) == ["mic"])
        var samples: [SyncSample] = []
        for _ in 0..<4 { samples.append(try await client.syncPing()) }
        let best = try #require(samples.min { $0.delayNs < $1.delayNs })
        #expect(best.delayNs >= 0 && best.t2 >= best.t1, "the phone stamps t2 and t3 in the same host clock")
        #expect(
            try await client.capSync(
                session: session, anchorMacNs: best.t1, offsetNs: Int64(best.offsetNs.rounded()), skewPpm: 0,
                rttNs: best.delayNs) == .armed)
        let start = HostClock.nowNs()
        #expect(try await client.capStart(session: session, startMacNs: start) == .recording)
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await client.capPause(session: session, atMacNs: HostClock.nowNs()) == .paused)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await client.capResume(session: session, atMacNs: HostClock.nowNs()) == .recording)
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await client.capStatus().elapsedNs > 0)
        let stopped = try await client.capStop(session: session, atMacNs: HostClock.nowNs())
        #expect(stopped.project == "cap-\(session)" && stopped.ended == CaptureEnded.stopped)
        let replayed = try await client.capStop(session: session, atMacNs: HostClock.nowNs())
        #expect(
            replayed.project == stopped.project && replayed.totalBytes == stopped.totalBytes
                && replayed.ended == stopped.ended, "a replayed stop answers as the first time")
        #expect(try await client.capList().map(\.state) == [.finished])
        #expect(try await client.list().allSatisfy { !$0.id.hasPrefix("cap-") }, "captures are never listed")

        let part = env.paths.tmp.appendingPathComponent("mac/cap-\(session).part", isDirectory: true)
        try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
        let manifest = try await client.pull(project: stopped.project, into: part)
        #expect(manifest.files.map(\.path) == ["tracks/mic.mov", "capture.json"])
        #expect(manifest.totalBytes == stopped.totalBytes)
        let folder = service.capture.store.folder(session)
        for f in manifest.files {
            #expect(
                try Data(contentsOf: part.appendingPathComponent(f.path))
                    == Data(contentsOf: folder.appendingPathComponent(f.path)),
                "\(f.path) arrives byte for byte")
        }
        let pulled = try EngineJSON.decode(
            CaptureManifest.self, from: Data(contentsOf: part.appendingPathComponent("capture.json")),
            strict: true)
        #expect(
            pulled.start_mac_ns == start && pulled.mac_device_id == Self.mac.deviceID
                && pulled.pauses_mac.count == 1)
        try await LinkFixtures.waitUntil("sent") { service.capture.sending == 1 }

        try await client.done(project: stopped.project, rev: manifest.rev)
        try await LinkFixtures.waitUntil("merged") { service.capture.merged }
        #expect(try await client.capList().first?.merged == true)

        await service.capture.leave()
        #expect(await service.advertisedTXT()?["cap"] == nil)
    }

    /// iOS ADR-071: while a capture is under way the listener keeps running in the background
    /// (a Mic capture with the phone locked); once it finishes there, the usual grace runs and
    /// the phone says bye{background}.
    @Test func aCaptureHoldsTheListenerAcrossTheBackground() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let center = NotificationCenter()
        let service = makeService(env, idle: IdleTimer(), center: center, capture: Self.captureEnvironment())
        defer {
            service.stop(center: center)
            try? LinkKeyStore(account: service.options.keyAccount).delete()
        }
        let key = try await pairedKey(service)
        await service.capture.enter(
            CaptureOfferRoles(mic: true, camera: nil), macID: nil, macName: "Test Mac")
        let client = try await LinkClient.connect(
            to: try endpoint(service), key: key, options: Self.macOptions)
        defer { Task { await client.close(reason: nil) } }
        let session = "0badc0de0badc0de"
        _ = try await client.capHello()
        _ = try await client.capArm(session: session, mic: true, camera: nil)
        #expect(service.holdForCapture)

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await Task.sleep(for: .seconds(1))
        #expect(service.port != nil && service.status != .paused, "the listener outlives the grace")
        let now = HostClock.nowNs()
        try await client.capSync(session: session, anchorMacNs: now, offsetNs: 0, skewPpm: 0, rttNs: 0)
        try await client.capStart(session: session, startMacNs: now)
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await client.capStatus().state == .recording)
        _ = try await client.capStop(session: session, atMacNs: HostClock.nowNs())
        try await LinkFixtures.waitUntil("released") { !service.holdForCapture }
        #expect(service.capture.state == .finished)

        try await LinkFixtures.waitUntil("bye after the grace") { service.status == .paused }
        do {
            try await client.ping()
            Issue.record("the phone should have said bye")
        } catch LinkClientError.peerBye(let reason) {
            #expect(reason == .background)
        }
        #expect(service.log.contains("background, held for capture"))
    }

    private func endpoint(_ service: LinkService) throws -> LinkEndpoint {
        .hostPort("127.0.0.1", try #require(service.port))
    }

    /// ADR-081: a new name reaches a paired device on its next connection (`hello_ok`).
    @Test func aPairedDeviceSeesTheNewNameWhenItConnects() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let center = NotificationCenter()
        let service = makeService(env, idle: IdleTimer(), center: center)
        defer {
            service.stop(center: center)
            try? LinkKeyStore(account: service.options.keyAccount).delete()
        }
        let key = try await pairedKey(service)
        #expect(service.ownIdentity.deviceName == UIDevice.current.name)

        service.rename(to: "Studio iPad")
        await service.settle()
        try await LinkFixtures.waitUntil("listening again") {
            service.status == .listening && service.port != nil
        }
        #expect(service.ownIdentity.deviceName == "Studio iPad")
        let client = try await LinkClient.connect(
            to: try endpoint(service), key: key, options: Self.clientOptions)
        #expect(await client.peer.deviceName == "Studio iPad")
        await client.close()

        service.rename(to: "")
        #expect(service.deviceName == UIDevice.current.name, "empty goes back to the model name")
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
        // A G.5 Mac has no pair keys: it pairs the old way and connects with the link key.
        #expect(paired.keyID == nil && service.macs.first?.usesLinkKey == true)
        #expect(paired.key == (try service.ownKey()))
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

        // Control Center, a banner or an alert only make the app inactive: the Mac keeps copying.
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        try await client.ping()
        #expect(service.port != nil)

        // D.6: entering the background says bye{background} and stops listening, once the
        // connected Mac has had its grace to finish (the test's is short).
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await LinkFixtures.waitUntil("bye after the grace") { service.status == .paused }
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

    /// ADR-059 / desktop ADR-074: both ways. The Mac lists and pulls an export kept on the phone,
    /// sends an export (twice: the second is `already`), sends back the phone's own project
    /// (`already`) and an edited copy of it, which lands with a fresh id.
    @Test func aMacSendsAndFetchesProjectsAndExports() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let demoDir = URL(fileURLWithPath: try await env.makeDemo(seconds: 2))
        let center = NotificationCenter()
        let service = makeService(env, idle: IdleTimer(), center: center)
        defer {
            service.stop(center: center)
            try? LinkKeyStore(account: service.options.keyAccount).delete()
        }
        try service.pair(codeText: Self.code.text)
        await service.settle()
        let paired = try await LinkClient.pair(
            at: try endpoint(service), code: Self.code, options: Self.clientOptions
        ) { _ in }
        try await LinkFixtures.waitUntil("normal mode") {
            service.status == .listening && service.port != nil
        }
        let client = try await LinkClient.connect(
            to: try endpoint(service), key: paired.key, options: Self.clientOptions)
        defer { Task { await client.close() } }

        // Phone → Mac: an export kept for the Mac.
        let kept = service.exportsFolder.url.appendingPathComponent("Clip for Mac.mp4")
        try Data((0..<5000).map { UInt8($0 % 251) }).write(to: kept)
        let listed = try await client.exports()
        #expect(listed.map(\.id) == ["Clip for Mac.mp4"])
        let macFolder = env.paths.tmp.appendingPathComponent("mac-downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: macFolder, withIntermediateDirectories: true)
        let pulled = try await client.pullExport(id: "Clip for Mac.mp4", to: macFolder)
        #expect(try Data(contentsOf: pulled) == Data(contentsOf: kept))

        // Mac → phone: an export, twice.
        let video = env.paths.tmp.appendingPathComponent("From Mac.mp4")
        try Data((0..<9000).map { UInt8($0 % 13) }).write(to: video)
        let first = try await client.push(kind: .export, source: video)
        #expect(first == LandResult(name: "From Mac.mp4", already: false))
        #expect(
            try Data(contentsOf: service.exportsFolder.url.appendingPathComponent("From Mac.mp4"))
                == Data(contentsOf: video))
        let second = try await client.push(kind: .export, source: video)
        #expect(second.already)
        try await LinkFixtures.waitUntil("received status") {
            if case .received(_, false, true) = service.status { true } else { false }
        }
        // Desktop ADR-091: the phone reported the bytes it served and received, then cleared them.
        try await LinkFixtures.waitUntil("served progress") {
            service.log.contains("progress sending export")
                && service.log.contains("ended sending export completed")
                && service.log.contains("progress receiving export")
                && service.log.contains("ended receiving export completed")
        }
        #expect(service.served.items.isEmpty)

        // Mac → phone: the phone's own project comes back unchanged, then an edited copy.
        let same = try await client.push(kind: .project, source: demoDir)
        #expect(same.already)
        let edited = env.paths.tmp.appendingPathComponent(
            "mac/\(demoDir.lastPathComponent)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: edited.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: demoDir, to: edited)
        let jsonURL = edited.appendingPathComponent("project.json")
        var json = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: jsonURL)) as? [String: Any])
        json["title"] = "Edited on the Mac"
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]).write(to: jsonURL)
        let landed = try await client.push(kind: .project, source: edited)
        #expect(!landed.already)
        #expect(landed.name != demoDir.lastPathComponent)
        let library = try await EngineLibraryBackend(client: env.client).library()
        #expect(library.items.count == 2)
        let copy = try #require(library.items.first { $0.title == "Edited on the Mac" })
        #expect(
            LibraryProjectProvider.projectID(URL(fileURLWithPath: copy.dir))
                != LibraryProjectProvider.projectID(demoDir))
        try await LinkFixtures.waitUntil("project received") {
            if case .received(_, true, false) = service.status { true } else { false }
        }
        // The copy says which version it is by the `rev` its files were checked with.
        let sent = Rev.compute(try ProjectFiles.scan(edited, hashing: true).map(\.entry))
        let landedJSON = try JSONSerialization.jsonObject(
            with: Data(contentsOf: URL(fileURLWithPath: copy.dir).appendingPathComponent("project.json")))
        let from = try #require((landedJSON as? [String: Any])?["imported_from"] as? [String: Any])
        #expect(from["rev"] as? String == sent)
        #expect(LinkService.displayName("2026-12-01 09.30.00 Walk.sc") == "Walk")
        #expect(LinkService.displayName("Walk 2.sc") == "Walk 2")
        #expect(LinkService.displayName("clip.mp4") == "clip.mp4")
    }

    /// Desktop ADR-091: a Mac of that build pairs with a key for the pair alone (no link key
    /// crosses), connects with it and is renamed by what it says; forgetting it ends its open
    /// connection and refuses the next, while an older Mac paired the G.5 way keeps working.
    /// Forgetting that last older Mac replaces the link key, which then opens nothing.
    @Test func forgetLocksOutAPairKeyMacWhileAnOlderMacKeepsWorking() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let center = NotificationCenter()
        let service = makeService(env, idle: IdleTimer(), center: center)
        defer {
            service.stop(center: center)
            for m in service.macs { if let id = m.device_id { try? service.peerKey(id).delete() } }
            try? LinkKeyStore(account: service.options.keyAccount).delete()
        }
        let oldKey = try await pairedKey(service)
        #expect(service.serverKeys().acceptsLinkKey)

        let newMacID = String(repeating: "c0ffee00", count: 4)
        let newOptions = LinkClient.Options(
            app: "simple-capture-tests", connectTimeout: .seconds(5),
            identity: SCLink.DeviceInfo(
                deviceID: newMacID, deviceName: "Studio Mac", model: "Mac15,3", app: "simple-capture-tests",
                role: "mac"), usesPairKeys: true)
        let code = try PairingCode(
            secret: Data((0..<32).map { UInt8($0 &* 3 &+ 7) }), macID: "c0ffee00", macName: "New Mac")
        try service.pair(codeText: code.text)
        await service.settle()
        let paired = try await LinkClient.pair(at: try endpoint(service), code: code, options: newOptions) {
            _ in
        }
        let keyID = try #require(paired.keyID)
        #expect(paired.key != oldKey, "the pair's secret, not the phone's link key")
        try await LinkFixtures.waitUntil("listening with the new Mac") {
            service.status == .listening && service.port != nil
                && service.macs.contains { $0.key_id == keyID }
        }
        let newMac = try #require(service.macs.first { $0.key_id == keyID })
        #expect(newMac.device_id == newMacID && !newMac.usesLinkKey && newMac.mac_name == "New Mac")
        #expect(service.serverKeys().pairKeys.map(\.id) == [keyID] && service.serverKeys().acceptsLinkKey)

        let credential = LinkCredential.pairKey(
            LinkPairKey(id: keyID, secret: paired.key, deviceID: paired.deviceID))
        let newClient = try await LinkClient.connect(
            to: try endpoint(service), credential: credential, options: newOptions)
        _ = try await newClient.list()
        try await LinkFixtures.waitUntil("renamed from its hello") {
            service.macs.first { $0.key_id == keyID }?.mac_name == "Studio Mac"
        }
        await #expect(throws: (any Error).self, "the pair key is no link key") {
            _ = try await LinkClient.connect(
                to: try endpoint(service), key: paired.key, options: Self.clientOptions)
        }
        let oldClient = try await LinkClient.connect(
            to: try endpoint(service), key: oldKey, options: Self.clientOptions)
        _ = try await oldClient.list()

        try service.forget(try #require(service.macs.first { $0.key_id == keyID }))
        await service.settle()
        await #expect(throws: (any Error).self, "its open connection ended") {
            _ = try await newClient.list()
        }
        await #expect(throws: (any Error).self, "and it cannot connect again") {
            _ = try await LinkClient.connect(
                to: try endpoint(service), credential: credential, options: newOptions)
        }
        _ = try await oldClient.list()
        await oldClient.close()
        let again = try await LinkClient.connect(
            to: try endpoint(service), key: oldKey, options: Self.clientOptions)
        _ = try await again.list()
        await again.close()

        // The last older device goes: the link key is replaced and no longer accepted.
        try service.forget(try #require(service.macs.first))
        await service.settle()
        #expect(service.macs.isEmpty && !service.serverKeys().acceptsLinkKey)
        #expect(try service.ownKey() != oldKey)
        #expect(service.log.contains("link key replaced"))
        await #expect(throws: (any Error).self) {
            _ = try await LinkClient.connect(
                to: try endpoint(service), key: oldKey, options: Self.clientOptions)
        }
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
