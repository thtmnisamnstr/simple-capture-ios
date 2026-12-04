import Foundation

/// Projects and videos handed to simple-capture by another app (ADR-062): AirDrop's "Open in
/// simple-capture", the Files app, or the share sheet. A project (`.sc` package,
/// `com.simplecapture.project`) is copied into the Library through `library_land` (never
/// overwriting; a project already here is `already`); a video is copied into Exports.
nonisolated struct IncomingDocuments: Sendable {
    enum Outcome: Equatable, Sendable {
        case project(dir: String, already: Bool)
        case video(name: String)
    }

    enum Failure: LocalizedError, Equatable {
        case unsupported(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let name): "simple-capture can't open \u{201C}\(name)\u{201D}."
            case .failed(let why): "The item could not be added. \(why)"
            }
        }
    }

    let projects: URL
    let backend: any LibraryBackend

    static let projectExtension = "sc"

    func open(_ url: URL) async throws -> Outcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        let fm = FileManager.default
        let inbox = projects.appendingPathComponent("Inbox", isDirectory: true)
        let fromInbox = url.standardizedFileURL.path.hasPrefix(inbox.standardizedFileURL.path)
        defer { if fromInbox { try? fm.removeItem(at: url) } }
        if ext == Self.projectExtension {
            let stage = projects.appendingPathComponent(
                ".sc-incoming/opened/\(UUID().uuidString)", isDirectory: true)
            let staged = stage.appendingPathComponent(url.lastPathComponent, isDirectory: true)
            do {
                try fm.createDirectory(at: stage, withIntermediateDirectories: true)
                try fm.copyItem(at: url, to: staged)
                // Markers about the sending device's copy are not true here.
                for junk in [".lock", ".on-mac.json"] {
                    try? fm.removeItem(at: staged.appendingPathComponent(junk))
                }
                let r = try await backend.land(staged: staged.path, name: url.lastPathComponent)
                try? fm.removeItem(at: stage)
                return .project(dir: r.dir, already: r.already)
            } catch {
                try? fm.removeItem(at: stage)
                throw Failure.failed(EngineErrorText.of(error))
            }
        }
        if ExportsFolder.extensions.contains(ext) {
            let folder = ExportsFolder(projects: projects)
            folder.ensure()
            if let twin = PhoneLinkReceiver.twin(of: url, named: url.lastPathComponent, in: folder) {
                return .video(name: twin)
            }
            let tmp = projects.appendingPathComponent(
                ".sc-incoming/opened/\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                let copy = tmp.appendingPathComponent(url.lastPathComponent)
                try fm.copyItem(at: url, to: copy)
                let kept = try folder.adopt(copy)
                try? fm.removeItem(at: tmp)
                return .video(name: kept.lastPathComponent)
            } catch {
                try? fm.removeItem(at: tmp)
                throw Failure.failed(error.localizedDescription)
            }
        }
        throw Failure.unsupported(url.lastPathComponent)
    }
}
