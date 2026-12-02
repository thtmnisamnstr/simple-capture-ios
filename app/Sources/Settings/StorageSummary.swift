import Foundation
import Observation

/// What Settings > Storage shows: the space each project uses (from the engine's `library`
/// listing, D.8) and what is left on the device.
nonisolated struct StorageSummary: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var bytes: Int64
    }

    /// Largest first, then by title.
    var rows: [Row]
    var totalBytes: Int64
    /// nil when the volume does not say.
    var freeBytes: Int64?

    init(items: [ProjectSummary], freeBytes: Int64?) {
        rows = items.map { Row(id: $0.dir, title: $0.title, bytes: max($0.bytes, 0)) }
            .sorted { ($0.bytes, $1.title) > ($1.bytes, $0.title) }
        totalBytes = rows.reduce(0) { $0 + $1.bytes }
        self.freeBytes = freeBytes.flatMap { $0 == Int64.max || $0 < 0 ? nil : $0 }
    }

    static func format(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}

/// Loads the storage summary through the one `EngineClient`.
@Observable
final class StorageModel {
    private(set) var summary: StorageSummary?
    private(set) var error: String?

    func load(app: AppModel) async {
        guard let client = app.client else {
            error = app.startupError ?? "The engine did not start."
            return
        }
        do {
            let library = try await client.appDecoded("library", as: Library.self)
            summary = StorageSummary(items: library.items, freeBytes: app.paths.freeBytes())
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
