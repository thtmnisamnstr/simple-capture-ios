import Foundation
import Photos
import Testing
import UIKit

@testable import SimpleCapture

/// docs/PLAN.md D.6 free-space rule and the Photos and Files destinations.
@Suite struct ExportDestinationTests {
    @Test func refusesUnder500MB() {
        #expect(ExportSpaceCheck.verdict(availableBytes: 600_000_000) == .enough)
        #expect(ExportSpaceCheck.verdict(availableBytes: 500_000_000) == .enough)
        #expect(
            ExportSpaceCheck.verdict(availableBytes: 400_000_000) == .insufficient(neededBytes: 100_000_000))
        #expect(ExportSpaceCheck.verdict(availableBytes: 0) == .insufficient(neededBytes: 500_000_000))
    }

    @Test func estimatedSizeIsAddedToTheFloor() {
        #expect(
            ExportSpaceCheck.verdict(availableBytes: 700_000_000, estimatedBytes: 300_000_000)
                == .insufficient(neededBytes: 100_000_000))
        #expect(ExportSpaceCheck.verdict(availableBytes: 900_000_000, estimatedBytes: 300_000_000) == .enough)
        #expect(ExportSpaceCheck.verdict(availableBytes: 500_000_000, estimatedBytes: -5) == .enough)
    }

    @Test func messageSaysHowMuchIsNeeded() {
        let text = ExportSpaceCheck.message(neededBytes: 100_000_000)
        #expect(text.contains("100 MB"))
        #expect(text.contains("Free up"))
    }

    @Test func readsTheVolumeFreeSpace() throws {
        let bytes = try ExportSpaceCheck.availableBytes(at: FileManager.default.temporaryDirectory)
        #expect(bytes > 0)
    }

    @Test func gifsGoToPhotosAsPhotosAndVideosAsVideos() {
        #expect(PhotosExportDestination.resourceType(for: URL(fileURLWithPath: "/t/a.gif")) == .photo)
        #expect(PhotosExportDestination.resourceType(for: URL(fileURLWithPath: "/t/a.GIF")) == .photo)
        #expect(PhotosExportDestination.resourceType(for: URL(fileURLWithPath: "/t/a.mp4")) == .video)
        #expect(PhotosExportDestination.resourceType(for: URL(fileURLWithPath: "/t/a.mov")) == .video)
        #expect(PhotosExportDestination.resourceType(for: URL(fileURLWithPath: "/t/a.jpg")) == .photo)
    }

    @Test func onlyGrantedAccessSaves() {
        #expect(PhotosExportDestination.isAllowed(.authorized))
        #expect(PhotosExportDestination.isAllowed(.limited))
        #expect(!PhotosExportDestination.isAllowed(.denied))
        #expect(!PhotosExportDestination.isAllowed(.restricted))
        #expect(!PhotosExportDestination.isAllowed(.notDetermined))
    }

    @MainActor @Test func filesPickerReportsSavedAndCancelled() throws {
        let url = scratchURL("picked.mp4")
        try Data([0, 1, 2]).write(to: url)
        var outcomes: [FilesExportPicker.Outcome] = []
        let picker = FilesExportPicker(fileURLs: [url]) { outcomes.append($0) }
        let coordinator = picker.makeCoordinator()
        let controller = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        let saved = URL(fileURLWithPath: "/somewhere/picked.mp4")
        coordinator.documentPicker(controller, didPickDocumentsAt: [saved])
        coordinator.documentPickerWasCancelled(controller)
        coordinator.documentPicker(controller, didPickDocumentsAt: [])
        #expect(outcomes == [.saved(saved), .cancelled, .cancelled])
        try? FileManager.default.removeItem(at: url)
    }
}
