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

    @Test func theCopyWithTheSameChangeOpensFirst() {
        var changed = info
        changed.edited = ProjectEdit(at: 7)
        let local = [
            Handoff.Local(dir: "/d/Own.sc", projectIDs: ["p-1"], edited: ProjectEdit(at: 5)),
            Handoff.Local(dir: "/d/Copy.sc", projectIDs: ["x", "p-1"], edited: ProjectEdit(at: 7)),
        ]
        #expect(Handoff.plan(changed, local: local, peers: []) == .open(dir: "/d/Copy.sc"))
        #expect(Handoff.plan(info, local: local, peers: []) == .open(dir: "/d/Own.sc"))
        // One taken from that very version and changed here since comes next, before the project itself.
        let since = [
            Handoff.Local(dir: "/d/Own.sc", projectIDs: ["p-1"], edited: ProjectEdit(at: 5)),
            Handoff.Local(dir: "/d/Copy.sc", projectIDs: ["x", "p-1"], edited: ProjectEdit(at: 9, base: 7)),
        ]
        #expect(Handoff.plan(changed, local: since, peers: []) == .open(dir: "/d/Copy.sc"))
    }

    @Test func theOfferSaysWhereItChanged() {
        let newer = Handoff.Offer(dir: "/d", info: info, other: .newer)
        #expect(newer.text == "This project was changed later on MacBook.")
        let both = Handoff.Offer(dir: "/d", info: info, other: .both)
        #expect(both.text == "This project was changed here and on MacBook.")
    }

    @Test func aProjectAlreadyHereOpens() {
        let plan = Handoff.plan(
            info, localDirs: [("/d/Walk.sc", ["p-1"]), ("/d/Other.sc", ["p-2"])], peers: [])
        #expect(plan == .open(dir: "/d/Walk.sc"))
        // A copy that got a fresh id still answers to the original's id (imported_from).
        let copy = Handoff.plan(info, localDirs: [("/d/Walk 2.sc", ["fresh", "p-1"])], peers: [])
        #expect(copy == .open(dir: "/d/Walk 2.sc"))
        // Several matches: the advertised folder name wins.
        let both = Handoff.plan(
            info, localDirs: [("/d/Other.sc", ["x", "p-1"]), ("/d/2026-12-01 09.30.00 Walk.sc", ["p-1"])],
            peers: [])
        #expect(both == .open(dir: "/d/2026-12-01 09.30.00 Walk.sc"))
        // As the Mac: the project itself beats a copy of it, even one in the advertised folder.
        let own = Handoff.plan(
            info,
            localDirs: [("/d/2026-12-01 09.30.00 Walk.sc", ["fresh", "p-1"]), ("/d/Elsewhere.sc", ["p-1"])],
            peers: [])
        #expect(own == .open(dir: "/d/Elsewhere.sc"))
        // Among equals and no folder match, the newest folder name (dates lead the names).
        let newest = Handoff.plan(
            info, localDirs: [("/d/2026-11-01 Walk.sc", ["p-1"]), ("/d/2026-12-02 Walk.sc", ["p-1"])],
            peers: [])
        #expect(newest == .open(dir: "/d/2026-12-02 Walk.sc"))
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
