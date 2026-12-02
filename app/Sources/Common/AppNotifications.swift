import Foundation

/// App-wide notifications posted on the main thread by `AppLifecycle` (docs/PLAN.md D.6).
extension Notification.Name {
    /// The app became active again after `set_active(true)` and `audio_reset()`. Owners of a
    /// `MetalLayerView` re-attach or resize it (`MetalLayerView.reattach()`); exporters resume.
    static let scReattachPreview = Notification.Name("sc.reattachPreview")

    /// Memory warning: drop every Swift image cache (posters, timeline thumbnails). Posted after
    /// `Engine.memory_warning()`.
    static let scDropImageCaches = Notification.Name("sc.dropImageCaches")
}
