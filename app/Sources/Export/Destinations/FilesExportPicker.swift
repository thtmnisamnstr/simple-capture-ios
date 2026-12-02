import SwiftUI
import UIKit

/// The system "Save to Files" picker for a finished export (docs/PLAN.md D.7). The file is
/// copied to the place the user picks; the caller deletes its own copy afterwards.
struct FilesExportPicker: UIViewControllerRepresentable {
    enum Outcome: Equatable {
        case saved(URL)
        case cancelled
    }

    let fileURL: URL
    let onFinish: (Outcome) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
        picker.delegate = context.coordinator
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onFinish: (Outcome) -> Void

        init(onFinish: @escaping (Outcome) -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish(urls.first.map(Outcome.saved) ?? .cancelled)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish(.cancelled)
        }
    }
}
