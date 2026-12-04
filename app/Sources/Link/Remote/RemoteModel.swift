import Foundation
import Observation
import SCLink
import SCLinkProtocol

/// What the remote needs from one connection to the Mac (desktop ADR-085). `LinkClient` gives it;
/// tests use a fake.
nonisolated protocol RemoteTransport: Sendable {
    func state(since: Int64, waitMs: Int) async throws -> (seq: Int64, state: RemoteState)
    func action(_ kind: RemoteActionKind, expect: RemotePhase?, label: String?, source: String?) async throws
        -> (seq: Int64, state: RemoteState, pending: Bool)
    func sources() async throws -> (sources: [RemoteSource], pickOnMac: Bool)
    func close() async
}

nonisolated struct LinkRemoteTransport: RemoteTransport {
    let client: LinkClient

    func state(since: Int64, waitMs: Int) async throws -> (seq: Int64, state: RemoteState) {
        let r = try await client.remoteState(since: since, waitMs: waitMs)
        return (r.seq, r.state)
    }

    func action(_ kind: RemoteActionKind, expect: RemotePhase?, label: String?, source: String?) async throws
        -> (seq: Int64, state: RemoteState, pending: Bool)
    {
        let r = try await client.remoteAction(kind, expect: expect, label: label, source: source)
        return (r.seq, r.state, r.pending)
    }

    func sources() async throws -> (sources: [RemoteSource], pickOnMac: Bool) {
        let r = try await client.remoteSources()
        return (r.sources, r.pickOnMac)
    }

    func close() async { await client.close() }
}

/// The phone as a remote for the Mac's recorder (desktop ADR-085, ADR-069 here). One connection
/// waits for state changes (long poll); another sends actions, because a connection carries one
/// request at a time. When the Mac can't be reached it says so and tries again every few seconds.
@MainActor
@Observable
final class RemoteModel {
    enum Connection: Equatable {
        case connecting
        case connected
        /// Not reachable; trying again.
        case offline(String)
        /// Reachable but refusing (remote control off, or not paired any more).
        case refused(String)
    }

    let macName: String
    private(set) var connection: Connection = .connecting
    private(set) var state: RemoteState?
    private(set) var seq: Int64 = 0
    /// When `state` arrived, so the timer keeps going between updates.
    private(set) var stateAt = Date()
    /// The last action's refusal, shown until the next action.
    private(set) var notice: String?
    private(set) var acting = false
    private(set) var sources: [RemoteSource] = []
    private(set) var pickOnMac = false

    private let connect: @Sendable () async throws -> any RemoteTransport
    private var poller: (any RemoteTransport)?
    private var actor: (any RemoteTransport)?
    private var loop: Task<Void, Never>?
    private let retryAfter: Duration
    private let waitMs: Int

    init(
        macName: String, retryAfter: Duration = .seconds(3), waitMs: Int = remoteStateMaxWaitMs,
        connect: @escaping @Sendable () async throws -> any RemoteTransport
    ) {
        self.macName = macName
        self.connect = connect
        self.retryAfter = retryAfter
        self.waitMs = waitMs
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() async {
        loop?.cancel()
        loop = nil
        await poller?.close()
        await actor?.close()
        poller = nil
        actor = nil
    }

    private func run() async {
        while !Task.isCancelled {
            do {
                let p: any RemoteTransport
                if let poller { p = poller } else { p = try await connect() }
                poller = p
                let r = try await p.state(since: seq, waitMs: seq == 0 ? 0 : waitMs)
                connection = .connected
                apply(seq: r.seq, state: r.state)
            } catch {
                await poller?.close()
                poller = nil
                guard !Task.isCancelled else { return }
                connection = Self.connection(for: error, macName: macName)
                try? await Task.sleep(for: retryAfter)
            }
        }
    }

    private func apply(seq s: Int64, state st: RemoteState) {
        guard s >= seq else { return }
        seq = s
        state = st
        stateAt = Date()
    }

    /// The recorded time now: the Mac's, plus the time since it said so while recording.
    func elapsedNs(at now: Date = Date()) -> Int64 {
        guard let state else { return 0 }
        guard state.phase == .recording else { return state.elapsedNs }
        return state.elapsedNs + Int64(max(0, now.timeIntervalSince(stateAt)) * 1e9)
    }

    // MARK: Actions

    /// Record when idle, Stop while recording or paused.
    func toggleRecord() async {
        guard let phase = state?.phase else { return }
        let kind: RemoteActionKind = (phase == .recording || phase == .paused) ? .stop : .record
        await act(kind)
    }

    func togglePause() async {
        await act(state?.phase == .paused ? .resume : .pause)
    }

    func mark(label: String? = nil) async {
        let l = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        await act(.mark, label: (l?.isEmpty ?? true) ? nil : l)
    }

    func toggleCamera() async { await act(.camera) }

    func switchSource(_ id: String?) async { await act(.switch, source: id) }

    func loadSources() async {
        do {
            let r = try await transport().sources()
            sources = r.sources
            pickOnMac = r.pickOnMac
        } catch {
            notice = Self.describe(error, macName: macName)
        }
    }

    private func transport() async throws -> any RemoteTransport {
        if let actor { return actor }
        let t = try await connect()
        actor = t
        return t
    }

    private func act(_ kind: RemoteActionKind, label: String? = nil, source: String? = nil) async {
        guard !acting else { return }
        acting = true
        defer { acting = false }
        notice = nil
        do {
            let r = try await transport().action(kind, expect: state?.phase, label: label, source: source)
            apply(seq: r.seq, state: r.state)
            if kind == .mark { Announce.say("Marker added.") }
        } catch LinkClientError.remote(let code, _) where code == .changed {
            // The Mac moved on (someone pressed its own button): show what it does now.
            notice = "The recorder changed on \(macName). Check and try again."
            if let r = try? await transport().state(since: 0, waitMs: 0) { apply(seq: r.seq, state: r.state) }
        } catch {
            await actor?.close()
            actor = nil
            notice = Self.describe(error, macName: macName)
        }
    }

    // MARK: Words

    nonisolated static func connection(for error: any Error, macName: String) -> Connection {
        if case LinkClientError.remote(let code, _) = error, code == .forbidden || code == .unknownType {
            return .refused(describe(error, macName: macName))
        }
        return .offline(
            "Can\u{2019}t reach \(macName). Open simple-capture on it with Your Devices on, on the same Wi-Fi."
        )
    }

    nonisolated static func describe(_ error: any Error, macName: String) -> String {
        guard case LinkClientError.remote(let code, let message) = error else {
            if let e = error as? LinkClientError { return PeerSession.describe(e) }
            return error.localizedDescription
        }
        switch code {
        case .forbidden: return "Remote control is off on \(macName). Turn it on in its Your Devices."
        case .unknownType: return "\(macName) needs a newer simple-capture for remote control."
        default: return message.isEmpty ? PeerSession.describe(error) : message
        }
    }

    /// The status line: what the Mac is doing.
    nonisolated static func phaseText(_ s: RemoteState) -> String {
        switch s.phase {
        case .idle: "Not recording"
        case .countdown: s.countdownLeft.map { "Starting in \($0)\u{2026}" } ?? "Starting\u{2026}"
        case .recording: "Recording"
        case .paused: "Paused"
        case .stopping: "Saving\u{2026}"
        case .failed: s.error ?? "The recording stopped."
        default: s.phase.rawValue.capitalized
        }
    }
}
