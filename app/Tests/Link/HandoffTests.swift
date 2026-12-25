import Foundation
import SCLinkProtocol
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

    /// Desktop ADR-114: numbers travel as text, and versions before 0.2 say nothing.
    @Test func theTimeOfTheLastChangeTravels() {
        var changed = info
        changed.edited = ProjectEdit(at: 1_797_000_000_123, base: 1_796_000_000_000)
        #expect(changed.userInfo["edited_at"] == "1797000000123")
        #expect(changed.userInfo["edited_base"] == "1796000000000")
        #expect(Handoff.Info(userInfo: changed.userInfo) == changed)
        #expect(info.userInfo["edited_at"] == nil)
        var odd: [String: Any] = info.userInfo
        odd["edited_at"] = "soon"
        #expect(Handoff.Info(userInfo: odd)?.edited == nil)
    }

    @Test func theOfferSaysWhereItChanged() {
        let newer = Handoff.Offer(dir: "/d", info: info, other: .newer)
        #expect(newer.text == "This project was changed later on MacBook.")
        let both = Handoff.Offer(dir: "/d", info: info, other: .both)
        #expect(both.text == "This project was changed here and on MacBook.")
    }

    @Test func aPairedDeviceIsCopiedFromOtherwiseAskToPair() {
        let peer = PairedMac(
            mac_id: "0a1b2c3d", mac_name: "MacBook", paired_at: Date(), device_id: info.deviceID,
            model: "Mac",
            role: "mac")
        #expect(Handoff.plan(info, here: "/d/Walk.sc", peers: [peer]) == .open(dir: "/d/Walk.sc"))
        #expect(Handoff.plan(info, here: nil, peers: [peer]) == .copy(from: peer))
        let oneWay = PairedMac(mac_id: "0a1b2c3d", mac_name: "MacBook", paired_at: Date())
        #expect(Handoff.plan(info, here: nil, peers: [oneWay]) == .pairFirst(deviceName: "MacBook"))
    }
}
