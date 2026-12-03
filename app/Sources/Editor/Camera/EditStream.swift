import Foundation

/// Sends a panel's or a gesture's edits one at a time, in order, without piling up requests
/// while a finger moves (the desktop sends at most one drag edit per animation frame,
/// routes/Editor.svelte `camSend`).
///
/// - `push(coalesce:_:)` queues an edit. The op is made when it is sent, from the document as it
///   is then, so a control's change applies on top of the edits before it. While an edit with the
///   same `coalesce` key is still waiting, the new one replaces it (latest wins); Rust merges the
///   sent ones into one undo step.
/// - `end()` seals the run once everything queued before it is sent, so the next drag is its own
///   undo step.
final class EditStream {
    private enum Entry {
        case edit(key: String?, make: () -> EditOp?)
        case seal
    }

    private let send: (EditOp, String?) async -> Void
    private let sealRun: () async -> Void
    private var queue: [Entry] = []
    private var pump: Task<Void, Never>?

    init(send: @escaping (EditOp, String?) async -> Void, seal: @escaping () async -> Void) {
        self.send = send
        self.sealRun = seal
    }

    convenience init(model: EditorModel) {
        self.init(
            send: { [weak model] op, key in await model?.send(op, coalesce: key) },
            seal: { [weak model] in await model?.seal() })
    }

    /// True while edits are waiting or being sent.
    var busy: Bool { pump != nil }

    func push(coalesce key: String? = nil, _ make: @escaping () -> EditOp?) {
        if let key, case .edit(let last, _)? = queue.last, last == key {
            queue[queue.count - 1] = .edit(key: key, make: make)
        } else {
            queue.append(.edit(key: key, make: make))
        }
        start()
    }

    func push(_ op: EditOp?, coalesce key: String? = nil) {
        guard let op else { return }
        push(coalesce: key) { op }
    }

    func end() {
        if case .seal? = queue.last { return }
        queue.append(.seal)
        start()
    }

    /// Waits until everything queued so far has been sent (tests).
    func drain() async {
        while let p = pump { await p.value }
    }

    private func start() {
        guard pump == nil else { return }
        pump = Task { [weak self] in
            while let self, !self.queue.isEmpty {
                let next = self.queue.removeFirst()
                switch next {
                case .edit(let key, let make):
                    if let op = make() { await self.send(op, key) }
                case .seal:
                    await self.sealRun()
                }
            }
            self?.pump = nil
        }
    }
}
