#if DEBUG
    import Foundation

    /// `-scStoreShots 1`: `just store-shots` waits for this file in the app's tmp folder before it
    /// takes the screenshot, so the editor's preview has drawn its first frame.
    enum StoreShotReady {
        static var url: URL {
            URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("store-shot-ready")
        }

        static func clear() { try? FileManager.default.removeItem(at: url) }

        static func mark(after delay: Duration) {
            Task {
                try? await Task.sleep(for: delay)
                try? Data("ready".utf8).write(to: url)
            }
        }
    }
#endif
