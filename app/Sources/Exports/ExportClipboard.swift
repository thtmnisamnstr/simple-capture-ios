import UIKit

/// Copy for an exported video or GIF (ADR-079), as the Mac's Copy after an export: the file goes
/// on the pasteboard as a file of its own type, to paste into Mail, Messages or another app. The
/// item provider reads the file only when another app pastes it.
enum ExportClipboard {
    static func copy(_ url: URL, to pasteboard: UIPasteboard = .general) {
        let provider = NSItemProvider(contentsOf: url) ?? NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        pasteboard.setItemProviders([provider], localOnly: false, expirationDate: nil)
    }
}
