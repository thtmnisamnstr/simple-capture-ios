import Foundation
import Observation
import UIKit

/// One copy in iCloud (`sc_core::cloud::Entry`).
nonisolated struct CloudItem: Codable, Equatable, Identifiable, Sendable {
    var name: String
    var title: String
    var created_at: String?
    var duration_ns: Int64?
    var device_name: String
    var mine: Bool
    var copied_at: Int64
    var bytes: Int64
    var here_bytes: Int64
    var sent_bytes: Int64
    var in_library: Bool
    var problem: String?
    var usable: Bool
    /// How it compares with the copy here (desktop ADR-114).
    var other: OtherCopy? = nil

    var id: String { name }
}

/// What the last copy came to (`sc_core::cloud::Outcome`).
nonisolated struct CloudOutcome: Codable, Equatable, Sendable {
    var op: String
    var title: String
    var ok: Bool
    var cancelled: Bool?
    var already: Bool?
    var dir: String?
    var error: String?
}

nonisolated struct CloudRunning: Codable, Equatable, Sendable {
    var op: String
    var title: String
    var done_bytes: Int64
    var total_bytes: Int64
}

/// Reply of `cloud_status`.
nonisolated struct CloudStatus: Codable, Equatable, Sendable {
    /// iCloud Drive is on for this app.
    var ready: Bool
    var items: [CloudItem]
    var running: CloudRunning?
    var last: CloudOutcome?
}

nonisolated protocol CloudBackend: Sendable {
    func cloud(_ action: String, argsJSON: String) async throws -> Data
}

extension EngineClient: CloudBackend {
    /// Off the actor: the first look at iCloud can take seconds, and the editor waits for the actor.
    nonisolated func cloud(_ action: String, argsJSON: String) async throws -> Data {
        let engine = self.engine
        return try await Task.detached(priority: .userInitiated) {
            Data(try engine.app(action: action, argsJson: argsJSON).utf8)
        }.value
    }
}

/// Copies projects between the person's own devices through their iCloud (desktop ADR-101, iOS
/// ADR-098). Off at first; while it is off the engine is not even told where iCloud is.
@Observable
final class CloudCopies {
    enum Place: Equatable {
        case icloud
        /// A plain folder in iCloud's place, for tests and development.
        case folder(URL)
    }

    private(set) var isOn: Bool
    /// Nil until iCloud has answered once.
    private(set) var status: CloudStatus?
    /// Why the last request failed.
    private(set) var problem: String?

    @ObservationIgnored private var ready: (name: String, task: Task<Void, any Error>)?
    private let backend: any CloudBackend
    private let place: Place
    private let idFile: URL
    private let defaults: UserDefaults

    static let onKey = "cloud.on"
    static let title = "iCloud"
    static let about =
        "Copy projects between your devices when they aren\u{2019}t near each other. Copies go through your own iCloud Drive and count toward its storage. Only the projects you choose are copied."
    static let kept =
        "A copy leaves iCloud once another device adds it, or after 30 days. Your Library keeps its own."
    static let signedOut =
        "iCloud Drive isn\u{2019}t available. In the Settings app, sign in to iCloud and turn on iCloud Drive."
    static let removeQuestion = "It isn\u{2019}t in this Library. Delete it from iCloud for all your devices?"

    init(backend: any CloudBackend, place: Place, dataDir: URL, defaults: UserDefaults = .standard) {
        self.backend = backend
        self.place = place
        self.idFile = dataDir.appendingPathComponent("cloud-device")
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.onKey)
    }

    /// Where copies go in this build; nil when it isn't signed for iCloud, and then no screen
    /// mentions it. Asking iCloud without the entitlement would only ever answer "signed out".
    static func place(container: Any?, standIn: URL?) -> Place? {
        if let standIn { return .folder(standIn) }
        return (container as? String)?.isEmpty == false ? .icloud : nil
    }

    static func place(launch: LaunchArguments, dataDir: URL) -> Place? {
        place(
            container: Bundle.main.object(forInfoDictionaryKey: "SCCloudContainer"),
            standIn: launch.cloud == nil ? nil : dataDir.appendingPathComponent("cloud-stand-in"))
    }

    /// At launch: deletes this device's copies that are older than 30 days.
    func start() async {
        guard isOn else { return }
        _ = try? await call("cloud_expire")
    }

    func turn(on: Bool) async {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Self.onKey)
        problem = nil
        if on {
            await refresh()
        } else {
            status = nil
            if ready != nil { _ = try? await call("cloud_cancel") }
        }
    }

    func refresh() async {
        guard isOn else { return }
        do {
            let s = try EngineJSON.decode(CloudStatus.self, from: try await call("cloud_status"))
            if isOn { status = s }
        } catch {
            problem = EngineErrorText.of(error)
        }
    }

    /// Keeps `status` current until the task is cancelled.
    func follow() async {
        while !Task.isCancelled {
            await refresh()
            let moving =
                status.map { s in
                    s.running != nil || s.items.contains { $0.problem == nil && $0.sent_bytes < $0.bytes }
                } ?? false
            try? await Task.sleep(for: moving ? .milliseconds(500) : .seconds(4))
        }
    }

    func put(_ dir: String) async {
        await ask("cloud_put", ["name": (dir as NSString).lastPathComponent])
    }

    func take(_ item: CloudItem) async { await ask("cloud_take", ["item": item.name]) }
    func remove(_ item: CloudItem) async { await ask("cloud_remove", ["item": item.name]) }
    func cancel() async { await ask("cloud_cancel", [:]) }

    private func ask(_ action: String, _ args: [String: Any]) async {
        guard isOn else { return }
        do {
            _ = try await call(action, args)
            problem = nil
        } catch {
            problem = EngineErrorText.of(error)
        }
        await refresh()
    }

    private func call(_ action: String, _ args: [String: Any] = [:]) async throws -> Data {
        try await setUp()
        return try await backend.cloud(action, argsJSON: JSONArgs.encode(args))
    }

    /// Tells the engine once, and again when the device got a new name, but never during a copy:
    /// the engine would lose sight of it.
    private func setUp() async throws {
        let name = LinkDeviceDescription.name(defaults: defaults)
        if let ready, ready.name == name || status?.running != nil { return try await ready.task.value }
        var args = ["device_id": try deviceID(), "device_name": name]
        if case .folder(let url) = place { args["folder"] = url.path }
        let json = JSONArgs.encode(args)
        let task = Task { [backend] in _ = try await backend.cloud("cloud_setup", argsJSON: json) }
        ready = (name, task)
        do {
            try await task.value
        } catch {
            ready = nil
            throw error
        }
    }

    /// Kept out of backups: a second device restored from one would take this device's copies for
    /// its own and delete them.
    private func deviceID() throws -> String {
        if let id = try? String(contentsOf: idFile, encoding: .utf8), !id.isEmpty { return id }
        let id = UUID().uuidString.lowercased()
        try Data(id.utf8).write(to: idFile, options: .atomic)
        var url = idFile
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return id
    }

    // MARK: Words

    /// Where a copy is, under its title.
    static func detail(_ item: CloudItem) -> String {
        if let problem = item.problem { return problem }
        let size = bytes(item.bytes)
        if !item.mine {
            return "From \(item.device_name.isEmpty ? "another device" : item.device_name) \u{00B7} \(size)"
        }
        if item.sent_bytes < item.bytes {
            return "Uploading \u{00B7} \(bytes(item.sent_bytes)) of \(size)"
        }
        return "From this \(UIDevice.current.model) \u{00B7} \(size)"
    }

    /// Nil for a cancelled copy, which needs no words.
    static func text(_ o: CloudOutcome) -> String? {
        let title = "\u{201C}\(o.title)\u{201D}"
        if o.cancelled == true { return nil }
        if !o.ok {
            return "\(title) wasn\u{2019}t copied. \(o.error ?? "")".trimmingCharacters(in: .whitespaces)
        }
        if o.op == "put" { return "\(title) is in iCloud. It uploads in the background." }
        return o.already == true ? "\(title) was already in the Library." : "\(title) is in the Library."
    }

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
}

#if DEBUG
    extension CloudCopies {
        /// `-scCloud other`: the project in `dir` waits in iCloud as if another device had put it in,
        /// and is not in this Library.
        static func seedFromAnotherDevice(_ dir: String, client: EngineClient, folder: URL) async throws {
            let setup = JSONArgs.encode([
                "folder": folder.path, "device_id": "another-device", "device_name": "Studio Mac",
            ])
            _ = try await client.cloud("cloud_setup", argsJSON: setup)
            let name = JSONArgs.encode(["name": (dir as NSString).lastPathComponent])
            _ = try await client.cloud("cloud_put", argsJSON: name)
            while try EngineJSON.decode(
                CloudStatus.self, from: try await client.cloud("cloud_status", argsJSON: "")
            ).running != nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            try FileManager.default.removeItem(atPath: dir)
        }
    }
#endif
