import Foundation
import Photos

/// Saves a finished export to the photo library with add-only access (docs/PLAN.md D.7, M6.3).
/// The Info.plist carries `NSPhotoLibraryAddUsageDescription`.
nonisolated enum PhotosExportDestination {
    enum Failure: Error, Equatable, LocalizedError {
        case denied
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .denied:
                "simple-capture can't add to your photo library. You can change this in Settings, Privacy & Security, Photos."
            case .failed(let why): "The export could not be saved to Photos: \(why)"
            }
        }
    }

    /// A GIF goes in as a photo (Photos keeps it animated), and so do a saved frame and a cover.
    static func resourceType(for fileURL: URL) -> PHAssetResourceType {
        ["gif", "png", "jpg"].contains(fileURL.pathExtension.lowercased()) ? .photo : .video
    }

    static func isAllowed(_ status: PHAuthorizationStatus) -> Bool {
        status == .authorized || status == .limited
    }

    /// Asks for add-only access (the system asks the user once).
    static func requestAddOnlyAuthorization() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }

    /// Adds the file to the library as a new asset. The file is copied; the caller deletes it.
    static func save(_ fileURL: URL) async throws {
        guard isAllowed(await requestAddOnlyAuthorization()) else { throw Failure.denied }
        let type = resourceType(for: fileURL)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                options.originalFilename = fileURL.lastPathComponent
                PHAssetCreationRequest.forAsset().addResource(with: type, fileURL: fileURL, options: options)
            }
        } catch {
            throw Failure.failed(error.localizedDescription)
        }
    }
}
