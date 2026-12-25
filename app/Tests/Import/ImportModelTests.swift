import Foundation
import Testing

@testable import SimpleCapture

/// The Import sheet's state while a file from the Files app is copied.
@MainActor @Suite struct ImportModelTests {
    private struct CopyFailed: LocalizedError {
        var errorDescription: String? { "copy failed on purpose" }
    }

    @Test func aCanceledCopyDoesNotDisturbTheNextImport() async throws {
        let root = try CaptureTestSupport.tempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(
            projects: root.appendingPathComponent("Documents"), data: root.appendingPathComponent("data"),
            tmp: root.appendingPathComponent("tmp"), fonts: TestEngine.paths.fonts)
        for d in [paths.projects, paths.data, paths.tmp] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        let first = URL(fileURLWithPath: "/first.mov")
        let gates = [first: DispatchSemaphore(value: 0), root: DispatchSemaphore(value: 0)]
        let model = ImportModel(app: AppModel(paths: paths)) { url in
            gates[url]?.wait()
            throw CopyFailed()
        }
        var opened: [String] = []
        model.start(fileURL: first) { opened.append($0) }
        #expect(model.stage == .copying, "the sheet shows it, and Cancel works, while the file is copied")
        // Lets the first copy begin.
        try await Task.sleep(for: .milliseconds(100))
        model.cancel()
        #expect(model.stage == .choose)

        model.start(fileURL: root) { opened.append($0) }
        #expect(model.stage == .copying)
        gates[first]?.signal()
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.stage == .copying, "the canceled one ended without a word")
        gates[root]?.signal()
        for _ in 0..<200 where model.stage.isBusy { try await Task.sleep(for: .milliseconds(20)) }
        guard case .failed(let text) = model.stage else {
            Issue.record("stage \(model.stage)")
            return
        }
        #expect(text.contains("copy failed on purpose"))
        #expect(opened.isEmpty)
    }
}
