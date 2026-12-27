import CoreTransferable
import Foundation
import Photos
import UniformTypeIdentifiers

/// A movie handed over by the system photo picker, copied into the app's scratch folder
/// (`tmp/simple-capture/import/`). The picker needs no Photos permission. The copy is deleted
/// once the import has finished or failed.
nonisolated struct PickedMovie: Transferable, Sendable {
    let url: URL
    /// The picked file's name, without its ending.
    let title: String

    static var incomingDir: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("simple-capture", isDirectory: true)
            .appendingPathComponent("import", isDirectory: true)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedMovie(copying: received.file)
        }
    }

    /// Copies `file`, which the system may delete or lock again afterwards, into `incomingDir`.
    init(copying file: URL) throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try fm.createDirectory(at: Self.incomingDir, withIntermediateDirectories: true)
        let ext = file.pathExtension.isEmpty ? "mov" : file.pathExtension
        let dest = Self.incomingDir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try fm.copyItem(at: file, to: dest)
        url = dest
        title = file.deletingPathExtension().lastPathComponent
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Decides the G.1 import row. A picked asset's Photos subtype wins when the app may read it
/// (`PHAsset.mediaSubtypes.videoScreenRecording`); otherwise the user's choice in the sheet.
/// The app never asks for Photos read access just for this.
nonisolated enum ImportClassifier {
    static func kind(chosen: ImportKind, isScreenRecording: Bool?) -> ImportKind {
        switch isScreenRecording {
        case .some(true): .screenRecording
        case .some(false): .video
        case .none: chosen
        }
    }

    /// The `videoScreenRecording` subtype of the asset, or nil when it cannot be read without
    /// asking for permission.
    static func photosSaysScreenRecording(itemIdentifier: String?) -> Bool? {
        guard let itemIdentifier else { return nil }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: [itemIdentifier], options: nil)
        guard let asset = found.firstObject, asset.mediaType == .video else { return nil }
        return asset.mediaSubtypes.contains(.videoScreenRecording)
    }
}
