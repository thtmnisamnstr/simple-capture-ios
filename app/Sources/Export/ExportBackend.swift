import Foundation

/// What the export sheet asks of the engine. The app uses `EngineExportBackend`; unit tests use
/// a fake.
@MainActor
protocol ExportBackend: AnyObject {
    /// Opens the project in the editor session when it is not open, then `export_options`.
    func loadOptions() async throws -> ExportOptions
    /// `range`: only this part of the timeline; nil is the whole video.
    func estimate(_ settings: ExportSettings, range: TimeSpanNs?) async throws -> ExportEstimate
    func savePreset(name: String, settings: ExportSettings) async throws -> ExportStore
    func deletePreset(name: String) async throws -> ExportStore
    /// `EditorSession.start_export`; the run is wrapped for the writers.
    func startExport(_ settings: ExportSettings, range: TimeSpanNs?, outURL: URL) async throws
        -> any ExportFrameSource
    /// Closes the editor session when the sheet opened it.
    func close() async
}

extension ExportBackend {
    func estimate(_ settings: ExportSettings) async throws -> ExportEstimate {
        try await estimate(settings, range: nil)
    }

    func startExport(_ settings: ExportSettings, outURL: URL) async throws -> any ExportFrameSource {
        try await startExport(settings, range: nil, outURL: outURL)
    }
}

/// The real engine, through the one `EngineClient` actor (docs/PLAN.md D.5).
@MainActor
final class EngineExportBackend: ExportBackend {
    let client: EngineClient
    let projectDir: String
    private var openedHere = false

    init(client: EngineClient, projectDir: String) {
        self.client = client
        self.projectDir = projectDir
    }

    private func ensureOpen() async throws {
        if await client.openSessionDir == projectDir { return }
        _ = try await client.openEditor(dir: projectDir)
        openedHere = true
    }

    func loadOptions() async throws -> ExportOptions {
        try await ensureOpen()
        let data = try await client.editorRaw("export_options", argsJSON: EngineArgs.none)
        return try EngineJSON.decode(ExportOptions.self, from: data)
    }

    func estimate(_ settings: ExportSettings, range: TimeSpanNs?) async throws -> ExportEstimate {
        try await ensureOpen()
        let args = try EngineArgs.exportEstimate(settings, range: range)
        let data = try await client.editorRaw("export_estimate", argsJSON: args)
        return try EngineJSON.decode(ExportEstimate.self, from: data)
    }

    func savePreset(name: String, settings: ExportSettings) async throws -> ExportStore {
        let args = try EngineArgs.exportPresetSave(name: name, settings: settings)
        let data = try await client.appRaw("export_preset_save", argsJSON: args)
        return try EngineJSON.decode(ExportStore.self, from: data)
    }

    func deletePreset(name: String) async throws -> ExportStore {
        let args = try EngineArgs.exportPresetDelete(name: name)
        let data = try await client.appRaw("export_preset_delete", argsJSON: args)
        return try EngineJSON.decode(ExportStore.self, from: data)
    }

    func startExport(_ settings: ExportSettings, range: TimeSpanNs?, outURL: URL) async throws
        -> any ExportFrameSource
    {
        try await ensureOpen()
        let run = try await client.startExport(
            settingsJSON: try EngineJSON.encode(settings), rangeJSON: try EngineJSON.encode(range),
            outPath: outURL.path)
        return ExportRunSource(run)
    }

    func close() async {
        guard openedHere else { return }
        openedHere = false
        if await client.openSessionDir == projectDir {
            await client.closeEditor()
        }
    }
}

extension EngineClient {
    /// `app(action, args_json)` with ready-made JSON (the `[String: Any]` form cannot cross
    /// actors under strict concurrency).
    func appRaw(_ action: String, argsJSON: String) throws -> Data {
        Data(try engine.app(action: action, argsJson: argsJSON).utf8)
    }
}
