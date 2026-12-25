import Foundation
import SCLink
import SCLinkProtocol
import XCTest

/// docs/PLAN.md M9.3 and M9.4 through the real app: Copy to Mac is turned on in its screen, the
/// pairing code is pasted (debug builds; the simulator has no camera), and a `LinkClient` in this
/// test process plays the Mac over 127.0.0.1 (`-scLinkLoopback`, no Bonjour, trap 22): it pairs
/// with a fixed secret, lists, pulls the demo project (every file checked against its SHA-256 and
/// the `rev`), reports `done`, and gets `bye{background}` when the app leaves the screen. The Mac
/// app itself (desktop D6) does not exist yet.
final class LinkUITests: XCTestCase {
    static let port: UInt16 = 47_391
    static let code = try! PairingCode(
        secret: Data((0..<32).map { UInt8(255 - $0) }), macID: "0badcafe", macName: "UI Test Mac")
    static let options = LinkClient.Options(app: "simple-capture-uitests", connectTimeout: .seconds(5))
    static var endpoint: LinkEndpoint { .hostPort("127.0.0.1", port) }

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Waits for a row, scrolling to it: a sheet on an iPad is shorter and builds rows as they show.
    @MainActor
    private func reach(_ app: XCUIApplication, _ id: String, timeout: Double = 15) -> Bool {
        let row = element(app, id)
        let end = Date().addingTimeInterval(timeout)
        while !row.waitForExistence(timeout: 2), Date() < end {
            element(app, "link-status").swipeUp(velocity: .slow)
        }
        return row.exists
    }

    /// Retries `body` until it succeeds or `timeout` passes (the app's listener starts
    /// asynchronously after a tap).
    @MainActor
    private func eventually<T>(
        _ what: String, timeout: Duration = .seconds(30), _ body: @MainActor () async throws -> T
    ) async throws -> T {
        let deadline = ContinuousClock.now + timeout
        while true {
            do {
                return try await body()
            } catch {
                if ContinuousClock.now > deadline {
                    XCTFail("\(what): \(error)")
                    throw error
                }
                try await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    struct NotYet: Error {}

    /// Polls `condition` until it holds or `seconds` pass.
    @MainActor
    private func until(_ seconds: Double, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return condition()
    }

    @MainActor
    func testCopyToMacPairsPullsAndSaysByeInTheBackground() async throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scFresh", "1", "-scDemo", "1", "-scScreen", "link", "-scLinkLoopback", "\(Self.port)",
        ]
        app.launch()

        let toggle = app.switches["link-enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        XCTAssertEqual(toggle.value as? String, "0", "Copy to Mac starts off")
        XCTAssertFalse(element(app, "link-paste-code").exists, "pairing appears only once it is on")
        let done = element(app, "link-done")
        let settled = await until(10) { done.exists && done.isHittable }
        XCTAssertTrue(settled, "the sheet has settled")
        for _ in 0..<3 where toggle.value as? String != "1" {
            toggle.switches.firstMatch.tap()
            _ = await until(3) { toggle.value as? String == "1" }
        }
        XCTAssertEqual(toggle.value as? String, "1", "Copy to Mac is on")
        XCTAssertTrue(element(app, "link-status").waitForExistence(timeout: 10))
        XCTAssertTrue(reach(app, "link-no-macs"))

        // Pair by pasting the code, then play the Mac's half of the pairing.
        let field = element(app, "link-paste-code")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(Self.code.text)
        element(app, "link-paste-pair").tap()
        let paired = try await eventually("pairing") {
            try await LinkClient.pair(at: Self.endpoint, code: Self.code, options: Self.options) { _ in }
        }
        XCTAssertEqual(paired.key.count, 32)
        let mac = element(app, "link-mac")
        XCTAssertTrue(reach(app, "link-mac"))
        XCTAssertTrue(mac.label.contains("UI Test Mac"), mac.label)
        // Desktop ADR-091: a G.5 Mac pairs the earlier way; the row says Forget may not lock it out.
        XCTAssertTrue(mac.label.contains("Paired by an earlier version"), mac.label)

        // List until the demo project is ready, then pull it.
        let client = try await eventually("connect") {
            try await LinkClient.connect(to: Self.endpoint, key: paired.key, options: Self.options)
        }
        let demo = try await eventually("demo listed") { () async throws -> ProjectSummary in
            guard let p = try await client.list().first(where: { $0.title == "Demo" && $0.state == .ready })
            else {
                throw NotYet()
            }
            return p
        }
        let part = FileManager.default.temporaryDirectory.appendingPathComponent(
            "link-ui-\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: part) }
        try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
        let manifest = try await client.pull(project: demo.id, into: part)
        XCTAssertEqual(manifest.files.last?.path, "project.json")
        XCTAssertTrue(manifest.files.first?.path.hasPrefix("tracks/") == true)
        XCTAssertFalse(manifest.files.contains { $0.path.hasPrefix("thumbs/") || $0.path.hasPrefix(".") })
        for f in manifest.files {
            let url = part.appendingPathComponent(f.path)
            XCTAssertEqual(try FileHash.sha256(of: url), f.sha256, f.path)
        }
        XCTAssertEqual(Rev.compute(manifest.files), manifest.rev)
        try await client.done(project: demo.id, rev: manifest.rev)
        // The form is a lazy list: bring the status row back on screen.
        for _ in 0..<3 where !element(app, "link-status").exists { app.swipeDown() }
        let status = element(app, "link-status")
        let copied = await until(10) { status.label.contains("is on") }
        XCTAssertTrue(copied, status.label)

        // D.6: leaving the screen says bye{background}, after up to 25 s for a connected device
        // to finish what it was copying (ADR-066).
        XCUIDevice.shared.press(.home)
        let left = Date()
        var bye: ByeReason?
        while bye == nil, Date().timeIntervalSince(left) < 40 {
            do {
                try await client.ping()
                try await Task.sleep(for: .seconds(1))
            } catch LinkClientError.peerBye(let reason) {
                bye = reason
            }
        }
        XCTAssertEqual(bye, .background, "the phone should have said bye")
        await client.close(reason: nil)

        // Back on screen, the listener returns and the same key works.
        app.activate()
        let again = try await eventually("reconnect") {
            try await LinkClient.connect(to: Self.endpoint, key: paired.key, options: Self.options)
        }
        let projects = try await again.list()
        XCTAssertEqual(projects.first { $0.id == demo.id }?.rev, manifest.rev)
        await again.close()
    }

    /// Desktop ADR-091 through the screen: a Mac of that build pairs with a key for the pair
    /// alone (no "earlier version" note), and Forget in the list locks it out at once.
    @MainActor
    func testAMacWithAPairKeyIsLockedOutWhenForgotten() async throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-scFresh", "1", "-scScreen", "link", "-scLinkLoopback", "\(Self.port)", "-scLinkOn", "1",
        ]
        app.launch()
        let field = element(app, "link-paste-code")
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(Self.code.text)
        element(app, "link-paste-pair").tap()
        let options = LinkClient.Options(
            app: "simple-capture-uitests", connectTimeout: .seconds(5),
            identity: SCLink.DeviceInfo(
                deviceID: String(repeating: "0badcafe", count: 4), deviceName: "UI Test Mac",
                model: "Mac15,3",
                app: "simple-capture-uitests", role: "mac"), usesPairKeys: true)
        let paired = try await eventually("pairing") {
            try await LinkClient.pair(at: Self.endpoint, code: Self.code, options: options) { _ in }
        }
        let keyID = try XCTUnwrap(paired.keyID, "the phone offers pair keys")
        let credential = LinkCredential.pairKey(
            LinkPairKey(id: keyID, secret: paired.key, deviceID: paired.deviceID))
        let mac = element(app, "link-mac")
        XCTAssertTrue(reach(app, "link-mac"))
        XCTAssertTrue(mac.label.contains("UI Test Mac"), mac.label)
        XCTAssertFalse(mac.label.contains("earlier version"), mac.label)
        let client = try await eventually("connect") {
            try await LinkClient.connect(to: Self.endpoint, credential: credential, options: options)
        }
        _ = try await client.list()

        mac.swipeLeft()
        let forget = app.buttons["Forget"]
        XCTAssertTrue(forget.waitForExistence(timeout: 5))
        forget.tap()
        XCTAssertTrue(reach(app, "link-no-macs"))
        var ended = false
        for _ in 0..<20 where !ended {
            do {
                _ = try await client.list()
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                ended = true
            }
        }
        XCTAssertTrue(ended, "the forgotten Mac's connection ends")
        do {
            let again = try await LinkClient.connect(
                to: Self.endpoint, credential: credential, options: options)
            await again.close()
            XCTFail("a forgotten Mac must not connect again")
        } catch {}
    }
}
