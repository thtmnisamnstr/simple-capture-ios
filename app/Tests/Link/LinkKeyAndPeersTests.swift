import Foundation
import Security
import Testing

@testable import SimpleCapture

/// docs/PLAN.md G.5 Keys: one random 32-byte key in the Keychain, this device only, replaced by
/// Forget All Macs; the paired Macs file never holds a key.
struct LinkKeyAndPeersTests {
    @Test func theKeyIsStableThirtyTwoBytesThisDeviceOnlyAndReplaceable() throws {
        let store = LinkKeyStore(account: "link-key-test-\(UUID().uuidString)")
        defer { try? store.delete() }
        #expect(try store.read() == nil)
        let key = try store.key()
        #expect(key.count == 32)
        #expect(try store.key() == key, "made once")
        #expect(try LinkKeyStore(account: store.account).key() == key, "kept in the Keychain")
        #expect(store.accessibility() == (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String))
        let replaced = try store.replace()
        #expect(replaced.count == 32 && replaced != key)
        #expect(try store.key() == replaced)
    }

    @Test func peersKeepADeviceIDAndMacNamesButNoKey() throws {
        let dir = try LinkFixtures.tempDir("link-peers")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = LinkPeerFile(directory: dir)
        let first = file.load()
        #expect(LinkPeerFile.isDeviceID(first.device_id))
        #expect(file.load().device_id == first.device_id)
        _ = try file.add(PairedMac(mac_id: "0a1b2c3d", mac_name: "Studio", paired_at: Date()))
        let c = try file.add(PairedMac(mac_id: "0a1b2c3d", mac_name: "Studio Mac", paired_at: Date()))
        #expect(c.macs.map(\.mac_name) == ["Studio Mac"], "pairing again replaces the entry")
        let text = try String(contentsOf: file.url, encoding: .utf8)
        #expect(!text.contains("key"))
        #expect(try file.removeAllMacs().macs.isEmpty)
        #expect(file.load().device_id == first.device_id)
    }

    @Test func settingsSummarisesTheSwitchAndTheMacs() {
        #expect(CopyToMacSettingsSection.summary(enabled: false, macs: 2) == "Off")
        #expect(CopyToMacSettingsSection.summary(enabled: true, macs: 0) == "On")
        #expect(CopyToMacSettingsSection.summary(enabled: true, macs: 1) == "On, 1 device")
        #expect(CopyToMacSettingsSection.summary(enabled: true, macs: 3) == "On, 3 devices")
    }

    @Test func aDeniedLocalNetworkSaysWhereToTurnItOn() {
        #expect(LinkService.failureText("dns(-65570): PolicyDenied").contains("Local Network"))
        #expect(!LinkService.failureText("posix(48)").contains("Local Network"))
    }
}

extension LinkKeyAndPeersTests {
    @Test func debugLaunchArgumentsPickTheLoopbackListener() {
        #expect(LinkLaunchOptions.parse(["app"]) == LinkLaunchOptions())
        let o = LinkLaunchOptions.parse(["app", "-scLinkLoopback", "47391", "-scLinkOn", "1"])
        #expect(o.loopbackPort == 47391 && o.startOn)
        #expect(LinkLaunchOptions.parse(["app", "-scLinkOn", "1"]).startOn == false, "only with loopback")
        let loopback = LinkService.Options.loopback(port: 47391)
        #expect(!loopback.advertise && loopback.loopbackOnly && loopback.port == 47391)
        #expect(loopback.keyAccount != LinkService.Options.standard.keyAccount)
        #expect(LinkService.Options.standard.advertise && !LinkService.Options.standard.loopbackOnly)
    }
}
