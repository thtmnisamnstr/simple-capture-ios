import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md G.4 decode and round-trip fixtures. Rust tests in rust/sc-mobile/tests/ write real
/// examples to rust/sc-mobile/tests/fixtures/<key>[.<variant>].json; the folder is copied into
/// this bundle as "fixtures". Every file is checked with the mirror its key names; a file whose
/// key is not in the table, or that does not decode, fails. Names starting with "_" are skipped.
/// The naming scheme is docs/adr-drafts/mirrors-fixture-names.md.
@Suite struct MirrorFixtureTests {
    struct Check: Sendable {
        let run: @Sendable (Data) throws -> Void
    }

    static func decodes<T: Decodable & SendableMetatype>(_ type: T.Type) -> Check {
        Check { data in _ = try EngineJSON.decode(T.self, from: data) }
    }

    static func roundTrips<T: Codable & SendableMetatype>(_ type: T.Type) -> Check {
        Check { data in
            if let diff = try MirrorCheck.roundTrip(T.self, data) {
                throw FixtureError.roundTrip("\(T.self): \(diff)")
            }
        }
    }

    static func event(_ name: String) -> Check {
        Check { data in
            let event = try EngineEvent.decode(name: name, json: String(decoding: data, as: UTF8.self))
            if case .other = event { throw FixtureError.roundTrip("\(name) is not a known event") }
        }
    }

    enum FixtureError: Error, CustomStringConvertible {
        case roundTrip(String)
        var description: String {
            switch self {
            case .roundTrip(let s): s
            }
        }
    }

    /// Fixture key → the check it gets.
    static let table: [String: Check] = {
        var t: [String: Check] = [:]
        for name in [
            "editor-doc", "editor-playhead", "editor-frame", "editor-media", "export-state",
            "export-progress", "library-changed", "engine-log",
        ] {
            t[name] = event(name)
        }
        t["app-library"] = decodes(Library.self)
        t["app-library_item"] = decodes(ProjectSummary?.self)
        t["app-library_rename"] = decodes(LibraryRenameResult.self)
        t["app-poster"] = decodes(String.self)
        t["app-fonts"] = decodes(FontsResult.self)
        t["app-export_options"] = decodes(ExportOptions.self)
        t["app-export_preset_save"] = decodes(ExportStore.self)
        t["app-export_preset_delete"] = decodes(ExportStore.self)
        t["app-recovery"] = decodes([RecoveryReport].self)
        t["editor-open"] = decodes(EditorState.self)
        t["editor-state"] = decodes(EditorState.self)
        for action in ["edit", "undo", "redo", "seal", "copy", "cut", "paste"] {
            t["editor-\(action)"] = decodes(DocUpdate.self)
        }
        t["editor-play"] = decodes(PlayState.self)
        t["editor-pause"] = decodes(PlayState.self)
        t["editor-silences"] = decodes(Silences.self)
        t["editor-rename"] = decodes(String.self)
        t["editor-background_image"] = decodes(Background.self)
        t["editor-fonts"] = decodes(FontsResult.self)
        t["editor-export_options"] = decodes(ExportOptions.self)
        t["editor-export_estimate"] = decodes(ExportEstimate.self)
        t["project"] = decodes(ProjectV1.self)
        t["roundtrip-TextItem"] = roundTrips(TextItem.self)
        t["roundtrip-Redaction"] = roundTrips(Redaction.self)
        t["roundtrip-Canvas"] = roundTrips(ProjectCanvas.self)
        t["roundtrip-Background"] = roundTrips(Background.self)
        t["roundtrip-CameraKey"] = roundTrips(CameraKey.self)
        t["roundtrip-SegmentFraming"] = roundTrips(SegmentFraming.self)
        t["roundtrip-Speed"] = roundTrips(Speed.self)
        t["roundtrip-ExportSettings"] = roundTrips(ExportSettings.self)
        t["roundtrip-EditOp"] = roundTrips(EditOp.self)
        t["roundtrip-Doc"] = roundTrips(Doc.self)
        return t
    }()

    /// `editor-doc.after_split.json` → `editor-doc`.
    static func key(of file: URL) -> String {
        let base = file.deletingPathExtension().lastPathComponent
        return String(base.split(separator: ".", maxSplits: 1).first ?? Substring(base))
    }

    static func fixtureFiles() throws -> [URL] {
        let bundle = Bundle(for: MirrorBundleToken.self)
        let dir = try #require(
            bundle.url(forResource: "fixtures", withExtension: nil), "no fixtures folder in the test bundle")
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @Test func fixturesFolderIsBundled() throws {
        let files = try Self.fixtureFiles()
        #expect(files.contains { $0.lastPathComponent == "_placeholder.json" })
    }

    @Test func everyFixtureDecodesWithItsMirror() throws {
        for file in try Self.fixtureFiles() where !file.lastPathComponent.hasPrefix("_") {
            let key = Self.key(of: file)
            guard let check = Self.table[key] else {
                Issue.record("fixture \(file.lastPathComponent): no mirror is registered for key \"\(key)\"")
                continue
            }
            do {
                try check.run(try Data(contentsOf: file))
            } catch {
                Issue.record("fixture \(file.lastPathComponent): \(error)")
            }
        }
    }

    @Test func keysIgnoreTheVariant() {
        #expect(Self.key(of: URL(fileURLWithPath: "/f/editor-doc.after_split.json")) == "editor-doc")
        #expect(Self.key(of: URL(fileURLWithPath: "/f/roundtrip-Canvas.radial.json")) == "roundtrip-Canvas")
        #expect(Self.key(of: URL(fileURLWithPath: "/f/app-library.json")) == "app-library")
        #expect(Self.table["roundtrip-Canvas"] != nil)
    }

    /// The checks themselves catch what they must: run them on in-memory samples.
    @Test func checksCatchBadInput() throws {
        let roundTrip = try #require(Self.table["roundtrip-TextItem"])
        try roundTrip.run(Data(MirrorRoundTripTests.textItem.utf8))
        let withUnknown = MirrorRoundTripTests.textItem.replacingOccurrences(
            of: #""layer":2"#, with: #""layer":2,"new_rust_field":1"#)
        #expect(throws: (any Error).self) { try roundTrip.run(Data(withUnknown.utf8)) }
        let event = try #require(Self.table["editor-playhead"])
        #expect(throws: (any Error).self) { try event.run(Data(#"{"playing":true}"#.utf8)) }
    }
}
