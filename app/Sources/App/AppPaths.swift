import Foundation

/// Where things live on the phone (docs/PLAN.md D.5): projects in Documents/ (visible in the
/// Files app and Finder's file sharing), engine data in Application Support, scratch in tmp, the
/// bundled fonts and the voice in the app bundle.
nonisolated struct AppPaths: Sendable {
    let projects: URL
    let data: URL
    let tmp: URL
    let fonts: URL
    var voice = Bundle.main.resourceURL!.appendingPathComponent("voice", isDirectory: true)

    static func standard() -> AppPaths {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("simple-capture", isDirectory: true)
        let tmp = fm.temporaryDirectory.appendingPathComponent("simple-capture", isDirectory: true)
        let fonts = Bundle.main.resourceURL!.appendingPathComponent("fonts", isDirectory: true)
        for d in [docs, support, tmp] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return AppPaths(projects: docs, data: support, tmp: tmp, fonts: fonts)
    }

    /// Bytes free on the volume that holds the projects.
    func freeBytes() -> Int64 {
        let values = try? projects.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? Int64.max
    }

    /// D.6: recording stops, and export and import refuse to start, under this much free space.
    static let minimumFreeBytes: Int64 = 500 * 1024 * 1024
}
