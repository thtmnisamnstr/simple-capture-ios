import CoreTransferable
import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A simple-capture project folder (`.sc`), declared in Info.plist (ADR-062).
    nonisolated static let simpleCaptureProject = UTType(exportedAs: "com.simplecapture.project")
}

/// A project dragged out of the Library (iPad drag and drop, ADR-063): the package itself.
struct ProjectPackage: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .simpleCaptureProject) { SentTransferredFile($0.url) }
    }
}

/// A video or GIF dragged out of Exports.
struct ExportFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .movie) { SentTransferredFile($0.url) }
        FileRepresentation(exportedContentType: .gif) { SentTransferredFile($0.url) }
    }
}

/// Something dropped on the Library: a video (becomes a project) or a project package (added).
struct DroppedItem: Transferable {
    enum Kind { case video, project }

    let url: URL
    let kind: Kind

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .simpleCaptureProject) { received in
            DroppedItem(url: try copy(received.file), kind: .project)
        }
        FileRepresentation(importedContentType: .movie) { received in
            DroppedItem(url: try copy(received.file), kind: .video)
        }
    }

    /// The dropped file is only valid during the import call: copy it somewhere of ours.
    static func copy(_ url: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "dropped-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: dest)
        return dest
    }
}
