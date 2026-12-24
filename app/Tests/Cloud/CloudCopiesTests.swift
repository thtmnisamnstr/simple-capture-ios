import Foundation
import Testing

@testable import SimpleCapture

/// ADR-098 with a plain folder in iCloud's place, as desktop ADR-101's tests.
@MainActor
@Suite struct CloudCopiesTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
        "cloud-\(UUID().uuidString)", isDirectory: true)

    private func defaults(_ name: String? = nil) -> UserDefaults {
        let d = UserDefaults(suiteName: "cloud-\(UUID().uuidString)")!
        if let name { LinkDeviceDescription.setName(name, defaults: d) }
        return d
    }

    private func copies(_ env: EngineTestEnvironment, _ defaults: UserDefaults) -> CloudCopies {
        CloudCopies(
            backend: env.client, place: .folder(folder), dataDir: env.paths.data, defaults: defaults)
    }

    private func finished(_ c: CloudCopies) async throws -> CloudStatus {
        for _ in 0..<2000 {
            await c.refresh()
            if let s = c.status, s.running == nil, s.last != nil { return s }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CancellationError()
    }

    @Test func aProjectGoesFromOneDeviceToAnother() async throws {
        let (here, there) = (try EngineTestEnvironment(), try EngineTestEnvironment())
        defer {
            here.remove()
            there.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let dir = try await here.makeDemo(seconds: 2)
        let a = copies(here, defaults("Kitchen iPad"))
        await a.put(dir)
        #expect(a.status == nil && !FileManager.default.fileExists(atPath: folder.path), "off at first")

        await a.turn(on: true)
        #expect(a.status?.ready == true && a.status?.items.isEmpty == true)
        await a.put(dir)
        let sent = try await finished(a)
        #expect(sent.last?.ok == true && sent.items.first?.mine == true, "\(sent)")
        #expect(a.problem == nil)

        let b = copies(there, defaults())
        await b.turn(on: true)
        let item = try #require(b.status?.items.first)
        #expect(item.device_name == "Kitchen iPad" && !item.mine && !item.in_library && item.usable)
        await b.take(item)
        let got = try await finished(b)
        let landed = try #require(got.last?.dir, "\(got)")
        #expect(got.items.isEmpty, "adding it frees the space in iCloud")
        let project = URL(fileURLWithPath: landed).appendingPathComponent("project.json")
        #expect(FileManager.default.fileExists(atPath: project.path))
        await a.refresh()
        #expect(a.status?.items.isEmpty == true)
    }

    @Test func aCopyThatIsGoneSaysSoAndOffForgetsTheList() async throws {
        let env = try EngineTestEnvironment()
        defer {
            env.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let c = copies(env, defaults())
        await c.turn(on: true)
        await c.put(try await env.makeDemo(seconds: 2))
        let item = try #require(try await finished(c).items.first)
        await c.remove(item)
        #expect(c.status?.items.isEmpty == true && c.problem == nil)
        await c.take(item)
        #expect(c.problem == "This copy was removed from iCloud.")
        await c.turn(on: false)
        #expect(c.status == nil && c.problem == nil && !c.isOn)
        await c.refresh()
        #expect(c.status == nil)
    }

    @Test func theSwitchAndTheDeviceOutliveTheApp() async throws {
        let env = try EngineTestEnvironment()
        defer {
            env.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let d = defaults()
        let first = copies(env, d)
        #expect(!first.isOn)
        await first.turn(on: true)
        await first.put(try await env.makeDemo(seconds: 2))
        _ = try await finished(first)
        let id = env.paths.data.appendingPathComponent("cloud-device")
        #expect(try id.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        let second = copies(env, d)
        #expect(second.isOn)
        await second.start()
        await second.refresh()
        #expect(second.status?.items.first?.mine == true)
    }

    @Test func aBuildThatIsNotSignedForICloudOffersNone() {
        #expect(CloudCopies.place(container: nil, standIn: nil) == nil)
        #expect(CloudCopies.place(container: "", standIn: nil) == nil)
        #expect(CloudCopies.place(container: "iCloud.example", standIn: nil) == .icloud)
        #expect(CloudCopies.place(container: nil, standIn: folder) == .folder(folder))
        #expect(CloudCopies.place(launch: LaunchArguments.parse(["app"]), dataDir: folder) == nil)
    }

    @Test func thePrivacyTextNamesICloudCopiesOnlyWhereTheyAreOffered() {
        #expect(!PrivacyPolicyView.sections(cloud: false).contains { $0.title == "iCloud" })
        let titles = PrivacyPolicyView.sections(cloud: true).map(\.title)
        #expect(titles.firstIndex(of: "iCloud") == titles.firstIndex(of: "Network").map { $0 + 1 })
    }

    @Test func wordsForACopy() {
        var item = CloudItem(
            name: "n", title: "Trip", device_name: "Studio Mac", mine: false, copied_at: 0,
            bytes: 200_000_000, here_bytes: 0, sent_bytes: 200_000_000, in_library: false, usable: true)
        #expect(CloudCopies.detail(item) == "From Studio Mac \u{00B7} 200 MB")
        item.device_name = ""
        #expect(CloudCopies.detail(item).hasPrefix("From another device"))
        item.mine = true
        item.sent_bytes = 50_000_000
        #expect(CloudCopies.detail(item) == "Uploading \u{00B7} 50 MB of 200 MB")
        item.problem = "iCloud is full."
        #expect(CloudCopies.detail(item) == "iCloud is full.")

        var out = CloudOutcome(op: "take", title: "Trip", ok: true)
        #expect(CloudCopies.text(out) == "\u{201C}Trip\u{201D} is in the Library.")
        out.already = true
        #expect(CloudCopies.text(out) == "\u{201C}Trip\u{201D} was already in the Library.")
        out = CloudOutcome(op: "put", title: "Trip", ok: false, error: "It is full.")
        #expect(CloudCopies.text(out) == "\u{201C}Trip\u{201D} wasn\u{2019}t copied. It is full.")
        out.cancelled = true
        #expect(CloudCopies.text(out) == nil)
    }
}
