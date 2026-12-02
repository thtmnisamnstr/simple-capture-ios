import EngineFFI
import Foundation
import UIKit

/// Layer calls for the editor's preview, made on the `EngineClient` actor like every other FFI
/// call that may block (docs/PLAN.md D.5): `attach_layer` waits for the render thread to make the
/// surface and `detach_layer` for it to drop it. The session handle comes from `openEditor`.
extension EngineClient {
    func attachLayer(_ session: EditorSession, layer: UInt64, widthPx: UInt32, heightPx: UInt32) throws {
        try session.attachLayer(layer: layer, widthPx: widthPx, heightPx: heightPx)
    }

    func detachLayer(_ session: EditorSession) {
        session.detachLayer()
    }
}

extension Notification.Name {
    /// Posted on the main thread by the app-wide lifecycle handler after the app became active
    /// and called `setActive(true)` and `audioReset()` (docs/PLAN.md D.6); the editor re-attaches
    /// its preview layer when it sees it. The string is the library stream's
    /// `Notification.Name.scReattachPreview` (`Common/AppNotifications.swift`); this separate
    /// symbol keeps the editor building on its own, and the integrator may replace it with that one.
    static let editorReattachPreview = Notification.Name("sc.reattachPreview")
}

/// User-facing text of an engine or Swift error: the desktop's English message for `ScError`.
nonisolated func engineErrorText(_ error: any Error) -> String {
    if case ScError.Message(let text) = error { return text }
    if let e = error as? LocalizedError, let d = e.errorDescription { return d }
    return error.localizedDescription
}

/// Keeps a view (and so its layer) alive until a layer call that uses it has returned, and lets
/// it be released on the main thread afterwards.
final class EditorLayerKeepAlive: @unchecked Sendable {
    let view: MetalLayerView

    init(_ view: MetalLayerView) { self.view = view }
}
