import CoreGraphics
import Foundation
import ImageIO
import SCLinkProtocol
import Testing

@testable import SimpleCapture

private let NS: Int64 = 1_000_000_000

/// Markers, the screen above the camera, saved frames, earlier versions and duplicates (desktop
/// ADR-110 to 115) against the REAL engine.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct PolishEngineTests {
    typealias Session = CameraFrameSoundEngineTests.Session

    @Test func markersAreAddedNamedAndDeletedAndBecomeChapters() async throws {
        let s = try await Session()
        var update = try await self.update(s, .upsertMarker(marker: Marker(id: "a", t_rec_ns: NS)))
        #expect(update.doc?.markers.map(\.id) == ["a"])
        #expect(update.chapters?.text == "", "only named markers are chapters")
        var marker = try #require(update.doc?.markers.first)
        marker.label = "Second part"
        update = try await self.update(s, .upsertMarker(marker: marker))
        #expect(update.chapters?.text == "0:00 Intro\n0:01 Second part")
        #expect(update.chapters?.youtube == false, "one marker is too few for YouTube")
        update = try await self.update(s, .deleteMarkers(ids: ["a"]))
        #expect(update.doc?.markers.isEmpty == true)
        #expect(try await s.undo().markers.first?.label == "Second part")
        await s.close()
    }

    @Test func theScreenGoesAboveTheCameraInATallFrameAndUndoes() async throws {
        let s = try await Session()
        try await s.edit(FrameEdits.setAspect(s.doc.output.canvas, .r9x16))
        #expect(!FrameEdits.isStacked(s.doc.output.canvas))
        try await s.edit(FrameEdits.setScreenAbove(s.doc.output.canvas, 0.6))
        #expect(s.doc.output.canvas.screen_above == 0.6)
        #expect(FrameEdits.isStacked(s.doc.output.canvas))
        try await s.edit(FrameEdits.setScreenAbove(s.doc.output.canvas, nil))
        #expect(s.doc.output.canvas.screen_above == nil)
        #expect(try await s.undo().output.canvas.screen_above == 0.6)
        await s.close()
    }

    @Test func aFrameIsSavedAtTheProjectsFullSize() async throws {
        let s = try await Session()
        let reply = try await s.env.client.editorRaw("export_frame", argsJSON: EngineArgs.exportFrame(at: NS))
        let url = URL(fileURLWithPath: try EngineJSON.decode(PosterReply.self, from: reply).path)
        #expect(url.pathExtension == "png")
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width >= 640 && image.width > image.height, "\(image.width)x\(image.height)")
        await s.close()
    }

    @Test func aDuplicateIsAProjectOfItsOwn() async throws {
        let s = try await Session()
        await s.env.client.closeEditor()
        let backend = EngineLibraryBackend(client: s.env.client)
        let name = (s.dir as NSString).lastPathComponent
        let copy = try await backend.duplicate(name: name)
        #expect(copy != s.dir)
        let items = try await backend.library().items
        #expect(items.count == 2)
        #expect(items.contains { $0.title == "Camera Proof copy" }, "\(items.map(\.title))")
        let original = LibraryProjectProvider.projectID(URL(fileURLWithPath: s.dir))
        #expect(LibraryProjectProvider.projectID(URL(fileURLWithPath: copy)) != original)
        await s.close()
    }

    /// The times are the engine's own; the other device's copies are made up around them.
    @Test func anotherDevicesCopyIsComparedWithTheOneHere() async throws {
        let s = try await Session()
        await s.env.client.closeEditor()
        let backend = EngineLibraryBackend(client: s.env.client)
        let name = (s.dir as NSString).lastPathComponent
        let id = try #require(LibraryProjectProvider.projectID(URL(fileURLWithPath: s.dir)))
        let here = try #require(try await backend.edits()[name])
        #expect(try await backend.edit(name: name) == here)
        let later = ProjectEdit(at: here.at + 5000, base: here.at)
        let found = try await backend.compare([
            CopyElsewhere(id: id, edited: here), CopyElsewhere(id: id, edited: later),
            CopyElsewhere(id: "", name: name, edited: later),
            CopyElsewhere(id: id, edited: ProjectEdit(at: here.at - 5000)),
            CopyElsewhere(id: id, edited: nil), CopyElsewhere(id: "elsewhere", edited: later),
        ])
        #expect(found == [.same, .newer, .newer, .older, nil, nil])
        await s.close()
    }

    private func update(_ s: Session, _ op: EditOp) async throws -> DocUpdate {
        try EngineJSON.decode(
            DocUpdate.self, from: try await s.env.client.editorRaw("edit", argsJSON: try EngineArgs.edit(op)))
    }
}
