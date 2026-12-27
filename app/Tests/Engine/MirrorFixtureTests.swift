import Foundation
import Testing

@testable import SimpleCapture

/// docs/PLAN.md G.4 decode and round-trip fixtures. Rust tests in rust/sc-mobile/tests/ write real
/// examples to rust/sc-mobile/tests/fixtures/ (names in docs/FFI.md, docs/FFI_RECORDING.md and
/// docs/adr-drafts/l2-library-fixture-table.md); the folder is copied into this bundle as
/// "fixtures". Every file is checked with the mirror its name maps to in `table`; a file with no
/// entry, an entry with no file, or a fixture that does not decode (or round-trip) fails.
@Suite struct MirrorFixtureTests {
    struct Check: Sendable {
        let run: @Sendable (Data) throws -> Void
    }

    static func decodes<T: Decodable & SendableMetatype>(_ type: T.Type) -> Check {
        Check { data in _ = try EngineJSON.decode(T.self, from: data) }
    }

    /// Decode strictly, encode again, compare the JSON trees (key order ignored, 1 == 1.0).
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

    /// Actions that reply `null`.
    static let null = Check { data in
        let value = try EngineJSON.decode(JSONValue.self, from: data)
        if !value.isNull { throw FixtureError.roundTrip("expected null, got \(value)") }
    }

    enum FixtureError: Error, CustomStringConvertible {
        case roundTrip(String)
        var description: String {
            switch self {
            case .roundTrip(let s): s
            }
        }
    }

    /// Fixture file name (without `.json`) → the check it gets.
    static let table: [String: Check] = {
        var t: [String: Check] = [:]

        // Engine.app replies (docs/FFI.md "app actions").
        t["app-library"] = decodes(Library.self)
        t["app-library-unreadable"] = decodes(Library.self)
        t["app-library-item"] = decodes(ProjectSummary?.self)
        t["app-library-item-recovered"] = decodes(ProjectSummary?.self)
        t["app-library-rename"] = decodes(LibraryRenameResult.self)
        t["app-library-land"] = decodes(LibraryLandResult.self)
        t["app-library-trash"] = null
        t["app-poster"] = decodes(PosterReply.self)
        t["app-compose-still"] = decodes(ComposeStill.Reply.self)
        t["app-fonts"] = decodes(FontsResult.self)
        t["app-recovery-report"] = decodes([RecoveryReport].self)
        t["app-default-camera-key"] = roundTrips(CameraKey.self)
        t["app-export-options"] = decodes(ExportOptions.self)
        t["app-export-preset-save"] = decodes(ExportStore.self)
        t["app-export-preset-delete"] = decodes(ExportStore.self)
        t["app-debug-make-demo"] = decodes(ProjectSummary.self)

        // EditorSession.call replies.
        t["editor-state"] = decodes(EditorState.self)
        for action in ["edit", "edit-unchanged", "undo", "redo", "seal", "copy", "cut", "paste"] {
            t["editor-\(action)"] = decodes(DocUpdate.self)
        }
        t["editor-play"] = decodes(PlayState.self)
        t["editor-pause"] = decodes(PlayState.self)
        t["editor-silences"] = decodes(Silences.self)
        t["editor-rename"] = decodes(String.self)
        t["editor-background-image"] = roundTrips(Background.self)
        t["editor-fonts"] = decodes(FontsResult.self)
        t["editor-effects"] = decodes(EffectLists.self)
        t["editor-stickers"] = decodes([StickerGroup].self)
        t["editor-sticker-picture"] = decodes(MadeFile.self)
        t["editor-export-options"] = decodes(ExportOptions.self)
        t["editor-export-estimate"] = decodes(ExportEstimate.self)
        t["editor-captions-status"] = decodes(CaptionsStatus.self)
        t["editor-captions-audio"] = decodes(CaptionsAudio.self)
        t["editor-captions-apply"] = Check { data in
            _ = try EngineJSON.decode(DocUpdate.self, from: data)
            _ = try EngineJSON.decode(CaptionsMade.self, from: data)
        }
        t["editor-speech-voices"] = decodes(SpeechVoices.self)
        t["editor-speech-look"] = decodes(SpeechLook.self)
        t["editor-speech-status"] = decodes(SpeechStatus.self)
        t["track-speech"] = decodes(Speech.self)
        t["editor-captions-remove"] = Check { data in
            _ = try EngineJSON.decode(DocUpdate.self, from: data)
            _ = try EngineJSON.decode(CaptionsRemoved.self, from: data)
        }

        // Events, by event name.
        let events: [(file: String, name: String)] = [
            ("event-editor-open", "editor-open"),
            ("event-editor-doc", "editor-doc"),
            ("event-editor-playhead", "editor-playhead"),
            ("event-editor-frame", "editor-frame"),
            ("event-editor-media-peaks", "editor-media"),
            ("event-editor-media-thumbs", "editor-media"),
            ("event-editor-media-camera-thumbs", "editor-media"),
            ("event-export-state-preparing", "export-state"),
            ("event-export-state-rendering", "export-state"),
            ("event-export-state-finalizing", "export-state"),
            ("event-export-state-done", "export-state"),
            ("event-export-state-failed", "export-state"),
            ("event-export-state-canceled", "export-state"),
            ("event-export-progress", "export-progress"),
            ("event-export-progress-no-eta", "export-progress"),
            ("event-library-changed", "library-changed"),
            ("event-project-renamed", "project-renamed"),
            ("event-engine-log", "engine-log"),
        ]
        for e in events { t[e.file] = event(e.name) }

        // Recording (docs/FFI_RECORDING.md): the specs Swift sends round-trip, replies decode.
        t["recording_begin_spec"] = roundTrips(RecordingSpec.self)
        t["recording_begin_import_spec"] = roundTrips(RecordingSpec.self)
        t["recording_begin_screen_spec"] = roundTrips(RecordingSpec.self)
        t["recording_begin_reply"] = decodes(RecordingBeginReply.self)
        t["recording_finish_result"] = roundTrips(RecordingResult.self)
        t["recording_summary"] = decodes(RecordingSummary.self)
        t["add_tracks_spec"] = roundTrips(AddTracksSpec.self)

        // Round-trip fixtures: every type Swift sends back inside an op (G.4).
        t["roundtrip-text-item"] = roundTrips(TextItem.self)
        t["roundtrip-text-item-solid-fill"] = roundTrips(TextItem.self)
        t["roundtrip-picture"] = roundTrips(Picture.self)
        t["roundtrip-picture-film"] = roundTrips(Picture.self)
        t["roundtrip-crop"] = roundTrips(Crop.self)
        t["roundtrip-look"] = roundTrips(Look.self)
        t["roundtrip-ramp"] = roundTrips(Ramp.self)
        for behind in ["nothing", "blur", "color", "picture"] {
            t["roundtrip-cutout-\(behind)"] = roundTrips(Cutout.self)
        }
        t["roundtrip-sound"] = roundTrips(Sound.self)
        t["roundtrip-redaction"] = roundTrips(Redaction.self)
        t["roundtrip-zoom"] = roundTrips(Zoom.self)
        t["roundtrip-annotation"] = roundTrips(Annotation.self)
        t["roundtrip-annotation-later-kind"] = roundTrips(Annotation.self)
        for kind in ["solid", "linear", "radial", "image"] {
            t["roundtrip-canvas-\(kind)"] = roundTrips(ProjectCanvas.self)
        }
        t["roundtrip-camera-key"] = roundTrips(CameraKey.self)
        t["roundtrip-segment-framing"] = roundTrips(SegmentFraming.self)
        t["roundtrip-speed"] = roundTrips(Speed.self)
        for variant in ["custom", "target-size", "gif"] {
            t["roundtrip-export-settings-\(variant)"] = roundTrips(ExportSettings.self)
        }
        for op in editOps { t["roundtrip-editop-\(op)"] = roundTrips(EditOp.self) }
        return t
    }()

    /// One round-trip fixture per `EditOp` (engine/crates/core/src/edit.rs).
    static let editOps = [
        "split", "trim", "delete-range", "delete-ranges", "delete-clips", "duplicate", "paste",
        "move-clip", "slide-clip", "set-speed", "set-muted", "set-linked", "set-camera-key",
        "set-camera-static", "delete-camera-key", "set-track-mix", "set-canvas", "upsert-text",
        "delete-text", "upsert-redaction", "delete-redactions", "upsert-zoom", "delete-zooms",
        "upsert-annotation", "delete-annotations", "set-segment-framing",
        "set-segment-framing-default", "add-camera-take", "add-redactions", "upsert-marker",
        "delete-markers", "delete-pictures", "repeat-sound", "sync-sound", "fit-sound",
        "set-fades", "set-transition",
        "set-transition-cut", "upsert-picture", "upsert-sound", "set-reversed", "set-ramp",
        "set-ramp-none", "set-crop", "set-look", "set-cutout", "set-camera-look",
        "set-camera-cutout", "set-camera-turn", "split-picture", "set-caption-look",
        "set-voice-effect", "set-cover", "set-cover-none",
    ]

    /// Fixtures whose Swift mirror lives in a file this stream does not own and is known to be
    /// incomplete. Each entry runs under `withKnownIssue`, so the test fails as soon as the mirror
    /// is fixed and the entry must be removed.
    /// Fixtures whose mirror is known to lag the Rust shape. Empty: every fixture decodes.
    static let knownGaps: [String: String] = [:]

    static func name(of file: URL) -> String {
        file.deletingPathExtension().lastPathComponent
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
        let names = Set(try Self.fixtureFiles().map(Self.name(of:)))
        #expect(names.count >= 96, "only \(names.count) fixtures in the bundle")
        #expect(names.contains("app-library"))
        #expect(names.contains("roundtrip-text-item"))
    }

    /// Every table entry names a fixture that exists, so a renamed or deleted fixture shows up.
    @Test func everyTableEntryHasAFixture() throws {
        let names = Set(try Self.fixtureFiles().map(Self.name(of:)))
        for key in Self.table.keys.sorted() where !names.contains(key) {
            Issue.record("table entry \"\(key)\" has no fixture file")
        }
    }

    @Test func everyFixtureDecodesWithItsMirror() throws {
        for file in try Self.fixtureFiles() {
            let name = Self.name(of: file)
            guard let check = Self.table[name] else {
                Issue.record("fixture \(file.lastPathComponent): no mirror is registered for it")
                continue
            }
            let data = try Data(contentsOf: file)
            if let gap = Self.knownGaps[name] {
                withKnownIssue(Comment(rawValue: gap)) { try check.run(data) }
                continue
            }
            do {
                try check.run(data)
            } catch {
                Issue.record("fixture \(file.lastPathComponent): \(error)")
            }
        }
    }

    /// The round-trip fixtures are exhaustive: each holds every field of its type, so every
    /// Swift field is exercised (the Rust literal has no `..Default::default()`).
    @Test func roundTripFixturesAreCheckedStrictly() throws {
        let roundTrips = try Self.fixtureFiles().map(Self.name(of:)).filter { $0.hasPrefix("roundtrip-") }
        #expect(roundTrips.count >= 25 + 13)
        let ops = Set(roundTrips.filter { $0.hasPrefix("roundtrip-editop-") })
        #expect(ops == Set(Self.editOps.map { "roundtrip-editop-\($0)" }))
    }

    /// The checks themselves catch what they must: run them on in-memory samples.
    @Test func checksCatchBadInput() throws {
        let roundTrip = try #require(Self.table["roundtrip-text-item"])
        try roundTrip.run(Data(MirrorRoundTripTests.textItem.utf8))
        let withUnknown = MirrorRoundTripTests.textItem.replacingOccurrences(
            of: #""layer":2"#, with: #""layer":2,"new_rust_field":1"#)
        #expect(throws: (any Error).self) { try roundTrip.run(Data(withUnknown.utf8)) }
        let event = try #require(Self.table["event-editor-playhead"])
        #expect(throws: (any Error).self) { try event.run(Data(#"{"playing":true}"#.utf8)) }
        let null = try #require(Self.table["app-library-trash"])
        #expect(throws: (any Error).self) { try null.run(Data("{}".utf8)) }
        let spec = try #require(Self.table["recording_finish_result"])
        #expect(throws: (any Error).self) {
            try spec.run(Data(#"{"t0_host_ns":1,"tracks":{},"future":true}"#.utf8))
        }
    }
}
