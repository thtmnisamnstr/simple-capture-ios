import Foundation

/// The export sheet's DEBUG launch arguments (docs/PLAN.md D.3 router), read here so the shared
/// `LaunchArguments` does not need to know them:
/// - `-scExportTo tmp`: finished exports go to `<tmp>/exported/` instead of Photos or Files, so a
///   UI test can export without a system picker or a Photos prompt.
/// - `-scExportPhase progress|done|failed`: shows that state with fixed numbers (screenshots).
nonisolated struct ExportLaunchOptions: Sendable, Equatable {
    var exportToTmp = false
    var previewPhase: String?

    static func parse(_ args: [String]) -> ExportLaunchOptions {
        var out = ExportLaunchOptions()
        #if DEBUG
            func value(_ key: String) -> String? {
                guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            out.exportToTmp = value("-scExportTo") == "tmp"
            out.previewPhase = value("-scExportPhase")
        #endif
        return out
    }

    static let current = ExportLaunchOptions.parse(ProcessInfo.processInfo.arguments)

    func destination(paths: AppPaths) -> ExportDestination? {
        exportToTmp ? .folder(paths.tmp.appendingPathComponent("exported", isDirectory: true)) : nil
    }
}
