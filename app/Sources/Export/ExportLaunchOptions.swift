import Foundation

/// The export sheet's DEBUG launch arguments (docs/PLAN.md D.3 router), read here so the shared
/// `LaunchArguments` does not need to know them:
/// - `-scExportTo tmp`: finished exports go to `<tmp>/exported/` instead of Photos or Files, so a
///   UI test can export without a system picker or a Photos prompt.
/// - `-scExportTo exports`: the sheet starts on Save to Exports (kept on the device, ADR-079).
/// - `-scExportPhase progress|done|failed`: shows that state with fixed numbers (screenshots).
/// - `-scExportMadeFor <id>`: the sheet starts on that "Made for" choice (`ExportChoices.madeFor`).
nonisolated struct ExportLaunchOptions: Sendable, Equatable {
    var exportToTmp = false
    var exportToExports = false
    var previewPhase: String?
    var madeFor: String?

    static func parse(_ args: [String]) -> ExportLaunchOptions {
        var out = ExportLaunchOptions()
        #if DEBUG
            func value(_ key: String) -> String? {
                guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
                return args[i + 1]
            }
            out.exportToTmp = value("-scExportTo") == "tmp"
            out.exportToExports = value("-scExportTo") == "exports"
            out.previewPhase = value("-scExportPhase")
            out.madeFor = value("-scExportMadeFor")
        #endif
        return out
    }

    static let current = ExportLaunchOptions.parse(ProcessInfo.processInfo.arguments)

    func destination(paths: AppPaths) -> ExportDestination? {
        if exportToTmp { return .folder(paths.tmp.appendingPathComponent("exported", isDirectory: true)) }
        if exportToExports { return .mac(ExportsFolder(projects: paths.projects).url) }
        return nil
    }
}
