import Foundation
import Testing

@testable import SimpleCapture

/// ADR-064: what continuing a project from another device does.
struct HandoffTests {
    let info = Handoff.Info(
        projectID: "p-1", folder: "2026-12-01 09.30.00 Walk.sc", title: "Walk",
        deviceID: "0a1b2c3d" + String(repeating: "e", count: 24), deviceName: "MacBook")

    @Test func userInfoRoundTrips() {
        #expect(Handoff.Info(userInfo: info.userInfo) == info)
        #expect(Handoff.Info(userInfo: ["title": "x"]) == nil)
    }

    @Test func aProjectAlreadyHereOpens() {
        let plan = Handoff.plan(info, localDirs: [("/d/Walk.sc", "p-1"), ("/d/Other.sc", "p-2")], peers: [])
        #expect(plan == .open(dir: "/d/Walk.sc"))
    }

    @Test func aPairedDeviceIsCopiedFromOtherwiseAskToPair() {
        let peer = PairedMac(
            mac_id: "0a1b2c3d", mac_name: "MacBook", paired_at: Date(), device_id: info.deviceID,
            model: "Mac",
            role: "mac")
        #expect(Handoff.plan(info, localDirs: [], peers: [peer]) == .copy(from: peer))
        let oneWay = PairedMac(mac_id: "0a1b2c3d", mac_name: "MacBook", paired_at: Date())
        #expect(Handoff.plan(info, localDirs: [], peers: [oneWay]) == .pairFirst(deviceName: "MacBook"))
    }
}
