import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import SimpleCapture

/// ADR-079: Copy puts the exported file on the pasteboard as a file of its own type.
@MainActor
struct ExportClipboardTests {
    private func file(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data([0, 1, 2, 3]).write(to: url)
        return url
    }

    @Test(arguments: [
        ("Walk.mp4", UTType.mpeg4Movie), ("Walk.mov", UTType.quickTimeMovie), ("Walk.gif", UTType.gif),
    ])
    func copiesTheFileWithItsType(name: String, type: UTType) throws {
        let pb = try #require(
            UIPasteboard(name: UIPasteboard.Name("sc-test-\(UUID().uuidString)"), create: true))
        defer { UIPasteboard.remove(withName: pb.name) }
        let url = try file(name)
        ExportClipboard.copy(url, to: pb)
        #expect(pb.numberOfItems == 1)
        let provider = try #require(pb.itemProviders.first)
        #expect(
            provider.hasItemConformingToTypeIdentifier(type.identifier),
            "\(provider.registeredTypeIdentifiers)")
        #expect(pb.types.contains(type.identifier), "\(pb.types)")
    }

    @Test func theFileKeepsItsName() throws {
        let pb = try #require(
            UIPasteboard(name: UIPasteboard.Name("sc-test-\(UUID().uuidString)"), create: true))
        defer { UIPasteboard.remove(withName: pb.name) }
        ExportClipboard.copy(try file("Morning walk.mp4"), to: pb)
        #expect(pb.itemProviders.first?.suggestedName == "Morning walk.mp4")
    }

    /// The UI test's `-scExportTo exports` starts the sheet on Save to Exports.
    @Test func launchOptionKeepsTheExportInExports() throws {
        let root = URL(fileURLWithPath: "/tmp/sc-paths")
        let paths = AppPaths(
            projects: root.appendingPathComponent("Documents"), data: root.appendingPathComponent("data"),
            tmp: root.appendingPathComponent("tmp"), fonts: root.appendingPathComponent("fonts"))
        let kept = ExportLaunchOptions.parse(["app", "-scExportTo", "exports"]).destination(paths: paths)
        #expect(kept == .mac(ExportsFolder(projects: paths.projects).url))
        #expect(ExportLaunchOptions.parse(["app"]).destination(paths: paths) == nil)
    }

    @Test func madeForArgument() {
        #expect(ExportLaunchOptions.parse(["app", "-scExportMadeFor", "vertical"]).madeFor == "vertical")
        #expect(ExportLaunchOptions.parse(["app"]).madeFor == nil)
        #expect(ExportChoices.madeFor.contains { $0.id == "vertical" })
    }
}
