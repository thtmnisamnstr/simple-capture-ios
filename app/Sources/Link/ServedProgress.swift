import Foundation
import SCLink
import SCLinkProtocol

/// An item another device is copying with this one while it serves (desktop ADR-091,
/// `LinkServerEvent.transferProgress`): a push it receives, or a project or video copied from it.
/// One per transfer id; the Your Devices status, the transfer banner and the copying Live
/// Activity read it.
nonisolated struct ServedProgress: Equatable, Identifiable, Sendable {
    /// `push:<token>`, `project:<id>` or `export:<id>`.
    var id: String
    var direction: ServedTransfer.Direction
    var kind: PushKind
    /// The project's title, the received folder's name as people read it, or the video's name.
    var title: String
    /// The other device's name from its `hello`; nil when it sent none (a G.5 Mac).
    var from: String?
    var doneBytes: Int64
    var totalBytes: Int64
    /// The pace since the transfer started or resumed (`TransferRate`); 0 while unknown.
    var bytesPerSecond: Int64

    var fraction: Double {
        totalBytes > 0 ? min(1, max(0, Double(doneBytes) / Double(totalBytes))) : 1
    }

    /// One line, in the Mac's words (desktop `servedText`): "Receiving “Walk” from Ada’s Mac ·
    /// 120 MB of 1.2 GB · About 2 minutes left" or "Ada’s Mac is copying “Walk” · …".
    var text: String {
        let who = from.flatMap { $0.isEmpty ? nil : $0 } ?? "another device"
        var line =
            direction == .receiving
            ? "Receiving \u{201C}\(title)\u{201D} from \(who)"
            : "\(who.prefix(1).uppercased())\(who.dropFirst()) is copying \u{201C}\(title)\u{201D}"
        if totalBytes > 0 {
            line += " · \(Self.bytes(doneBytes)) of \(Self.bytes(totalBytes))"
        }
        if let eta = Self.etaText(done: doneBytes, total: totalBytes, bytesPerSecond: bytesPerSecond) {
            line += " · \(eta)"
        }
        return line
    }

    /// The Mac's `etaText`: nothing while the pace is unknown or nothing is left.
    static func etaText(done: Int64, total: Int64, bytesPerSecond bps: Int64) -> String? {
        guard bps > 0, total > done else { return nil }
        let s = Double(total - done) / Double(bps)
        if s < 60 { return "Less than a minute left" }
        if s < 3600 {
            let m = Int((s / 60).rounded(.up))
            return "About \(m) minute\(m == 1 ? "" : "s") left"
        }
        let h = Int((s / 3600).rounded())
        return "About \(h) hour\(h == 1 ? "" : "s") left"
    }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    /// Captures for "Record for this Mac" (`project:cap-…`) have their own screen.
    static func isShown(_ t: ServedTransfer) -> Bool {
        !t.id.hasPrefix("project:cap-")
    }
}

/// The served items by id, in the order they started, with each one's pace.
nonisolated struct ServedProgressList: Sendable {
    private(set) var items: [ServedProgress] = []
    private var rates: [String: TransferRate] = [:]

    /// A `transferProgress`: adds the item or updates it in place. `title` names it (a project
    /// copied from here is reported by id). Returns false for an item that is not shown.
    @discardableResult
    mutating func progress(_ t: ServedTransfer, title: String, at now: ContinuousClock.Instant = .now) -> Bool
    {
        guard ServedProgress.isShown(t) else { return false }
        var rate = rates[t.id] ?? TransferRate()
        rate.add(doneBytes: t.doneBytes, at: now)
        rates[t.id] = rate
        let item = ServedProgress(
            id: t.id, direction: t.direction, kind: t.kind, title: title, from: t.peer?.deviceName,
            doneBytes: t.doneBytes, totalBytes: t.totalBytes, bytesPerSecond: rate.bytesPerSecond)
        if let i = items.firstIndex(where: { $0.id == t.id }) {
            items[i] = item
        } else {
            items.append(item)
        }
        return true
    }

    /// A `transferEnded`: the item goes (a resumed one comes back with the same id).
    mutating func ended(_ id: String) {
        items.removeAll { $0.id == id }
        rates[id] = nil
    }

    mutating func removeAll() {
        items = []
        rates = [:]
    }

    func title(of id: String) -> String? { items.first { $0.id == id }?.title }

    mutating func retitle(_ id: String, _ title: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].title = title
    }

    /// What is being copied into this device now, for the banner and the Live Activity.
    var receiving: ServedProgress? { items.first { $0.direction == .receiving } }
}
