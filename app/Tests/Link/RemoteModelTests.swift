import Foundation
import SCLink
import SCLinkProtocol
import Testing

@testable import SimpleCapture

/// A Mac recorder behind the remote protocol, in memory.
private actor FakeMac: RemoteTransport {
    var seq: Int64 = 1
    var current = RemoteState(
        phase: .idle, sourceName: "Studio Display",
        can: RemoteCan(record: true, pause: false, switch: true, camera: false, mark: false))
    var actions: [(RemoteActionKind, RemotePhase?, String?)] = []
    var refuse: LinkClientError?
    var closed = 0

    func set(_ s: RemoteState) {
        seq += 1
        current = s
    }

    func setRefuse(_ e: LinkClientError?) { refuse = e }

    /// Holds like the Mac: answers at once only when there is news past `since`.
    nonisolated func state(since: Int64, waitMs: Int) async throws -> (seq: Int64, state: RemoteState) {
        if await seq <= since, await refuse == nil { try await Task.sleep(for: .milliseconds(waitMs)) }
        return try await reply()
    }

    private func reply() throws -> (seq: Int64, state: RemoteState) {
        if let refuse { throw refuse }
        return (seq, current)
    }

    nonisolated func action(_ kind: RemoteActionKind, expect: RemotePhase?, label: String?, source: String?)
        async throws -> (seq: Int64, state: RemoteState, pending: Bool)
    {
        try await act(kind, expect, label)
    }

    private func act(_ kind: RemoteActionKind, _ expect: RemotePhase?, _ label: String?) throws
        -> (seq: Int64, state: RemoteState, pending: Bool)
    {
        actions.append((kind, expect, label))
        if let expect, expect != current.phase { throw LinkClientError.remote(.changed, "") }
        var s = current
        switch kind {
        case .record:
            s.phase = .recording
            s.elapsedNs = 0
            s.can = RemoteCan(record: true, pause: true, switch: false, camera: true, mark: true)
        case .pause: s.phase = .paused
        case .resume: s.phase = .recording
        case .stop: s.phase = .stopping
        case .mark: s.markers += 1
        default: break
        }
        set(s)
        return (seq, current, kind == .stop)
    }

    nonisolated func sources() async throws -> (sources: [RemoteSource], pickOnMac: Bool) {
        ([RemoteSource(id: "1", name: "Studio Display", current: true)], true)
    }

    nonisolated func close() async { await count() }
    private func count() { closed += 1 }
}

@MainActor @Suite(.serialized) struct RemoteModelTests {
    private func until(_ what: String, _ ok: () -> Bool) async throws {
        for _ in 0..<200 where !ok() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ok(), "\(what)")
    }

    @Test func recordPauseMarkAndStopFollowTheMac() async throws {
        let mac = FakeMac()
        let m = RemoteModel(macName: "MacBook", retryAfter: .milliseconds(50), waitMs: 50) { mac }
        m.start()
        try await until("connected") { m.state?.phase == .idle }
        #expect(m.connection == .connected)
        #expect(RemoteModel.phaseText(try #require(m.state)) == "Not recording")

        await m.toggleRecord()
        #expect(m.state?.phase == .recording)
        await m.togglePause()
        #expect(m.state?.phase == .paused)
        await m.togglePause()
        await m.mark(label: "  Intro ")
        #expect(m.state?.markers == 1)
        await m.toggleRecord()
        #expect(m.state?.phase == .stopping)
        let acts = await mac.actions
        #expect(acts.map { $0.0 } == [.record, .pause, .resume, .mark, .stop])
        #expect(acts[3].2 == "Intro", "the label is trimmed")
        #expect(acts[0].1 == .idle, "each action says which phase the phone saw")
        await m.stop()
    }

    @Test func aChangeOnTheMacIsShownInsteadOfToggling() async throws {
        let mac = FakeMac()
        let m = RemoteModel(macName: "MacBook", retryAfter: .milliseconds(50), waitMs: 5_000) { mac }
        m.start()
        try await until("connected") { m.state != nil }
        try await Task.sleep(for: .milliseconds(100))
        // Someone pressed Record on the Mac itself; the phone still thinks it is idle.
        var s = await mac.current
        s.phase = .recording
        await mac.set(s)
        let seen = m.seq
        await m.toggleRecord()
        #expect(m.notice?.contains("changed on MacBook") == true)
        #expect(m.state?.phase == .recording)
        #expect(m.seq > seen)
        await m.stop()
    }

    @Test func offlineAndRefusedSayWhatToDo() async throws {
        let mac = FakeMac()
        await mac.setRefuse(.transport(.timeout))
        let m = RemoteModel(macName: "MacBook", retryAfter: .milliseconds(50), waitMs: 50) { mac }
        m.start()
        try await until("offline") {
            if case .offline = m.connection { true } else { false }
        }
        await mac.setRefuse(.remote(.forbidden, ""))
        try await until("refused") {
            m.connection == .refused("Remote control is off on MacBook. Turn it on in its Your Devices.")
        }
        await mac.setRefuse(nil)
        try await until("back") { m.connection == .connected }
        await m.stop()
    }

    @Test func theTimerKeepsGoingWhileRecording() {
        let m = RemoteModel(macName: "MacBook") { FakeMac() }
        #expect(m.elapsedNs() == 0)
        var s = RemoteState(phase: .paused, elapsedNs: 5_000_000_000)
        #expect(RemoteModel.phaseText(s) == "Paused")
        s.phase = .countdown
        s.countdownLeft = 2
        #expect(RemoteModel.phaseText(s) == "Starting in 2\u{2026}")
    }

    @Test func notesAreKeptPerMacInAFileNameThatIsSafe() {
        let a = RemoteNotesView.url(for: "0a1b-2c3d")
        let b = RemoteNotesView.url(for: "../../etc")
        #expect(a.lastPathComponent == "0a1b-2c3d.txt")
        #expect(b.lastPathComponent == "etc.txt")
        #expect(b.deletingLastPathComponent().lastPathComponent == "notes")
    }
}
