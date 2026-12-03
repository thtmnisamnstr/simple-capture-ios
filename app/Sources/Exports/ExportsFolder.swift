import Foundation

/// Finished videos and GIFs kept on the device (ADR-059): exports made for the Mac, and exports a
/// Mac sent to this device. The folder is `Documents/Exports`, so the Files app shows it too; the
/// device link serves it to the Mac and receives into it.
nonisolated struct ExportsFolder: Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        var url: URL
        var bytes: Int64
        var modified: Date

        var id: String { url.lastPathComponent }
        var name: String { url.lastPathComponent }
        var isGIF: Bool { url.pathExtension.lowercased() == "gif" }
    }

    static let name = "Exports"
    static let extensions: Set<String> = ["mp4", "mov", "m4v", "gif"]

    let url: URL

    init(projects: URL) {
        url = projects.appendingPathComponent(Self.name, isDirectory: true)
    }

    init(url: URL) {
        self.url = url
    }

    func ensure() {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Newest first; dot files, folders and other kinds of file are left out.
    func items() -> [Item] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls =
            (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return
            urls
            .filter { Self.extensions.contains($0.pathExtension.lowercased()) }
            .compactMap { u -> Item? in
                guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else {
                    return nil
                }
                return Item(
                    url: u, bytes: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast
                )
            }
            .sorted { $0.modified > $1.modified }
    }

    /// A name not taken in the folder: `name`, then `name 2.ext`, `name 3.ext`, ….
    func freeName(_ name: String) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.appendingPathComponent(name).path) else { return name }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        for n in 2... {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !fm.fileExists(atPath: url.appendingPathComponent(candidate).path) { return candidate }
        }
        return name
    }

    /// Moves `file` in under a free name and returns where it went.
    @discardableResult
    func adopt(_ file: URL, as name: String? = nil) throws -> URL {
        ensure()
        let target = url.appendingPathComponent(freeName(name ?? file.lastPathComponent))
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    func delete(_ item: Item) throws {
        try FileManager.default.removeItem(at: item.url)
    }
}
