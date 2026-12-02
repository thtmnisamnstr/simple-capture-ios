import Foundation
import Testing

@testable import SimpleCapture

/// The Lab items that must PASS in the simulator (Text, Export, Decode at reduced size), run
/// through the same runners as the Lab screen against an engine on scratch folders.
@Suite(.serialized, .timeLimit(.minutes(5)))
struct LabSimulatorTests {
    static func context() throws -> (LabContext, URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("lab-tests-\(UUID().uuidString)")
        let fonts = try #require(Bundle.main.resourceURL?.appendingPathComponent("fonts"))
        let paths = AppPaths(
            projects: root.appendingPathComponent("projects"), data: root.appendingPathComponent("data"),
            tmp: root.appendingPathComponent("tmp"), fonts: fonts)
        for d in [paths.projects, paths.data, paths.tmp] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        let client = try EngineClient(paths: paths, appVersion: "lab-tests")
        let status: @Sendable (String) -> Void = { print("lab \(Date().timeIntervalSince1970): \($0)") }
        return (LabContext(client: client, paths: paths, quick: true, status: status), root)
    }

    private func describe(_ e: LabEvaluation) -> String {
        ([e.summary]
            + e.measurements.map { "\($0.name)=\($0.value) \($0.passed.map { $0 ? "ok" : "FAIL" } ?? "")" })
            .joined(separator: "; ")
    }

    @Test func textPasses() async throws {
        let (ctx, root) = try Self.context()
        defer { try? FileManager.default.removeItem(at: root) }
        let e = try await LabRunners.text(ctx)
        #expect(e.verdict == .pass, "\(describe(e))")
    }

    @Test func exportPasses() async throws {
        let (ctx, root) = try Self.context()
        defer { try? FileManager.default.removeItem(at: root) }
        let e = try await LabRunners.export(ctx)
        #expect(e.verdict == .pass, "\(describe(e))")
        #expect(e.measurements.contains { $0.name == "Codec" && $0.value == "avc1" })
        let left = try FileManager.default.contentsOfDirectory(atPath: ctx.paths.projects.path)
            .filter { $0.hasSuffix(".sc") }
        #expect(left.isEmpty, "the demo project is deleted afterwards: \(left)")
        #expect(
            !FileManager.default.fileExists(
                atPath: ctx.paths.tmp.appendingPathComponent("lab-export.mp4").path))
    }

    @Test func decodePasses() async throws {
        let (ctx, root) = try Self.context()
        defer { try? FileManager.default.removeItem(at: root) }
        let e = try await LabRunners.decode(ctx)
        #expect(e.verdict == .pass, "\(describe(e))")
        #expect(e.measurements.contains { $0.name == "Frames decoded" && $0.value == "300 of 300" })
    }

    @Test func twoCamerasSaysItNeedsADevice() async throws {
        let (ctx, root) = try Self.context()
        defer { try? FileManager.default.removeItem(at: root) }
        let e = try await LabRunners.twoCameras(ctx)
        #expect(e.verdict == .needsDevice)
    }
}
