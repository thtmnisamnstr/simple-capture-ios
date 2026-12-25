import Foundation
import Network
import SCLink

/// Forwards 127.0.0.1 connections to a device's port and holds what is sent there after `limit`
/// bytes until `letGo`, so a copy cannot end before a test acts on it, however slow the machine.
final class HeldRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "held-relay")
    private let target: UInt16
    private let limit: Int
    private let listener: NWListener
    private var forwarded = 0
    private var held = true
    private var waiting: [() -> Void] = []
    private var connections: [NWConnection] = []

    init(to target: UInt16, holdingAfter limit: Int) throws {
        (self.target, self.limit) = (target, limit)
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
    }

    func start() async throws -> LinkEndpoint {
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        for _ in 0..<500 {
            if let port = listener.port?.rawValue, port != 0 { return .hostPort("127.0.0.1", port) }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw LinkTestTimeout(what: "relay")
    }

    func letGo() {
        queue.async { [self] in
            held = false
            waiting.forEach { $0() }
            waiting = []
        }
    }

    func stop() {
        queue.async { [self] in
            listener.cancel()
            connections.forEach { $0.cancel() }
            (waiting, connections) = ([], [])
        }
    }

    private func accept(_ near: NWConnection) {
        let far = NWConnection(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: target) ?? .any, using: .tcp)
        connections += [near, far]
        near.start(queue: queue)
        far.start(queue: queue)
        pump(near, far, holds: true)
        pump(far, near, holds: false)
    }

    private func pump(_ from: NWConnection, _ to: NWConnection, holds: Bool) {
        if holds, held, forwarded >= limit {
            waiting.append { [weak self] in self?.pump(from, to, holds: holds) }
            return
        }
        from.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, ended, error in
            guard let self else { return }
            if holds { forwarded += data?.count ?? 0 }
            let last = ended || error != nil
            to.send(
                content: data, contentContext: last ? .finalMessage : .defaultMessage, isComplete: last,
                completion: .contentProcessed { [weak self] failed in
                    if !last, failed == nil { self?.pump(from, to, holds: holds) }
                })
        }
    }
}
