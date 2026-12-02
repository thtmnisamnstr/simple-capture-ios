import SwiftUI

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

/// What `-scScreen export` shows (debug router): a plain backdrop that opens the export sheet for
/// a project. With `-scDemo 1` it first makes a short demo project through the engine
/// (`debug_make_demo`); otherwise it uses the newest project in the library.
struct ExportDebugHost: View {
    let app: AppModel
    /// Seconds of demo footage; short so the UI test's export is quick.
    var demoSeconds = 3

    @State private var projectDir: String?
    @State private var problem: String?
    @State private var showing = false

    var body: some View {
        VStack(spacing: 16) {
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .accessibilityIdentifier("export-host-problem")
            } else if projectDir == nil {
                ProgressView("Making the demo project…")
            } else {
                Button {
                    showing = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("export-host-open")
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .sheet(isPresented: $showing) {
            if let projectDir {
                ExportSheet(app: app, projectDir: projectDir, onDone: { showing = false })
                    .dynamicTypeSize(app.launch.largestText ? .accessibility5 : .large)
            }
        }
        .task {
            guard projectDir == nil else { return }
            do {
                projectDir = try await findProject()
                showing = true
            } catch {
                problem = ExportSheetModel.describe(error)
            }
        }
    }

    private func findProject() async throws -> String {
        guard let client = app.client else {
            throw ExportHostError.message(app.startupError ?? "The engine did not start.")
        }
        if app.launch.demo {
            let args = try EngineJSON.args(["seconds": demoSeconds, "title": "Demo"])
            let data = try await client.appRaw("debug_make_demo", argsJSON: args)
            return try EngineJSON.decode(LibraryItem.self, from: data).dir
        }
        let data = try await client.appRaw("library", argsJSON: EngineArgs.none)
        guard let first = try EngineJSON.decode(Library.self, from: data).items.first else {
            throw ExportHostError.message("There is no project to export. Launch with -scDemo 1.")
        }
        return first.dir
    }
}

private enum ExportHostError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): text
        }
    }
}
