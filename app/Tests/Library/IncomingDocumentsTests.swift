import Foundation
import Testing

@testable import SimpleCapture

/// ADR-062: a project or video AirDropped or opened from Files lands in the Library or Exports.
@MainActor
@Suite(.serialized) struct IncomingDocumentsTests {
    @Test func anAirDroppedProjectLandsOnceAndTheInboxCopyGoes() async throws {
        let mac = try EngineTestEnvironment()
        let phone = try EngineTestEnvironment()
        defer {
            mac.remove()
            phone.remove()
        }
        let made = URL(fileURLWithPath: try await mac.makeDemo(seconds: 1))
        let inbox = phone.paths.projects.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let dropped = inbox.appendingPathComponent(made.lastPathComponent, isDirectory: true)
        try FileManager.default.copyItem(at: made, to: dropped)
        let incoming = IncomingDocuments(
            projects: phone.paths.projects, backend: EngineLibraryBackend(client: phone.client))

        let first = try await incoming.open(dropped)
        guard case .project(let dir, let already) = first else {
            Issue.record("a project")
            return
        }
        #expect(!already)
        #expect(FileManager.default.fileExists(atPath: dir))
        #expect(!FileManager.default.fileExists(atPath: dropped.path), "the Inbox copy is removed")
        let library = try await EngineLibraryBackend(client: phone.client).library()
        #expect(library.items.map(\.title) == ["Export Proof"])

        // From Files (not the Inbox): the same project again is already here and stays put.
        let again = try await incoming.open(made)
        #expect(again == .project(dir: dir, already: true))
        #expect(FileManager.default.fileExists(atPath: made.path))
    }

    @Test func aVideoGoesToExportsAndOtherFilesAreRefused() async throws {
        let env = try EngineTestEnvironment()
        defer { env.remove() }
        let incoming = IncomingDocuments(
            projects: env.paths.projects, backend: EngineLibraryBackend(client: env.client))
        let video = env.paths.tmp.appendingPathComponent("From Mac.mov")
        try Data(repeating: 3, count: 100).write(to: video)
        #expect(try await incoming.open(video) == .video(name: "From Mac.mov"))
        #expect(ExportsFolder(projects: env.paths.projects).items().map(\.name) == ["From Mac.mov"])
        let text = env.paths.tmp.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: text)
        await #expect(throws: IncomingDocuments.Failure.unsupported("notes.txt")) {
            _ = try await incoming.open(text)
        }
    }

    @Test func theAppDeclaresTheProjectPackageType() throws {
        let info = try #require(Bundle.main.infoDictionary)
        let types = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let project = try #require(
            types.first { $0["UTTypeIdentifier"] as? String == "com.simplecapture.project" })
        #expect((project["UTTypeConformsTo"] as? [String])?.contains("com.apple.package") == true)
        let tags = project["UTTypeTagSpecification"] as? [String: Any]
        #expect((tags?["public.filename-extension"] as? [String]) == ["sc"])
        let docs = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(
            docs.contains {
                ($0["LSItemContentTypes"] as? [String])?.contains("com.simplecapture.project") == true
            })
    }
}
