import SwiftUI
import VisionKit

/// Scans the Mac's pairing QR code with VisionKit's `DataScannerViewController` (docs/PLAN.md
/// G.5 pairing step 2). Calls `found` once with the first `SCPAIR1` code it sees; other codes
/// are ignored. The code itself is never shown or logged (trap 31).
struct PairingScannerSheet: View {
    let found: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if !DataScannerViewController.isSupported {
                    ContentUnavailableView(
                        "This device cannot scan codes", systemImage: "qrcode.viewfinder",
                        description: Text("Scanning needs a camera that supports Live Text."))
                } else if !DataScannerViewController.isAvailable {
                    ContentUnavailableView(
                        "Camera access is off", systemImage: "camera",
                        description: Text(
                            "To scan your Mac's code, allow camera access for simple-capture in Settings › Privacy & "
                                + "Security › Camera."))
                } else {
                    QRScanner(found: found)
                        .ignoresSafeArea(edges: .bottom)
                        .accessibilityLabel("Camera viewfinder")
                        .accessibilityHint("Point the camera at the code on your Mac's screen")
                        .overlay(alignment: .bottom) {
                            Text("Point the camera at the code on your Mac.")
                                .font(.callout)
                                .padding(12)
                                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                                .padding()
                        }
                }
            }
            .navigationTitle("Scan Pairing Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("link-scan-cancel")
                }
            }
        }
        .accessibilityIdentifier("link-scanner")
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
            recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true
        )
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        context.coordinator.found = found
        if !vc.isScanning { try? vc.startScanning() }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var found: (String) -> Void
        private var done = false

        init(found: @escaping (String) -> Void) {
            self.found = found
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            for item in addedItems {
                guard !done, case .barcode(let code) = item, let text = code.payloadStringValue,
                    text.hasPrefix("SCPAIR1.")
                else { continue }
                done = true
                dataScanner.stopScanning()
                found(text)
            }
        }
    }
}
