import Foundation

/// The parts of a project that "Add yourself afterward" plays (docs/PLAN.md D.7, M7.4): the main
/// video file and the sound files, all in recording time (on a phone project file time is
/// recording time, G.3), read from `project.json`.
nonisolated struct AddYourselfClip: Equatable, Sendable {
    var projectDir: URL
    var title: String
    var videoURL: URL
    var audioURLs: [URL]
    var durationNs: Int64
    var hasCamera: Bool
    var hasMicrophone: Bool

    enum LoadError: LocalizedError, Equatable {
        case unreadable(String)
        case noVideo
        case notPlayable
        case alreadyHasCamera
        case notFinished

        var errorDescription: String? {
            switch self {
            case .unreadable(let why): "This project can't be read. \(why)"
            case .noVideo: "This project has no video to play."
            case .notPlayable: "This project's video can't be played on this device."
            case .alreadyHasCamera:
                "This project already has a camera video. You can add yourself only to a project without one."
            case .notFinished: "This project is still being recorded or needs repair."
            }
        }
    }

    /// The few `project.json` fields this needs. Read leniently rather than through the full
    /// `ProjectV1` mirror, which refuses projects whose `recording.ios` has no `kind` (the
    /// engine's demo project writes `{"origin":"demo"}`); see the l2-import contract notes.
    struct Peek: Decodable {
        struct Track: Decodable {
            var id: String
            var kind: String
            var file: String
            var container: String
            var duration_ns: Int64?
        }
        struct Recording: Decodable {
            var start_host_ns: Int64
            var stop_host_ns: Int64?
            var tracks: [Track]
        }
        var title: String
        var state: ProjectState
        var recording: Recording
    }

    /// Files AVFoundation can play; synthetic `.sctrk` tracks cannot.
    static func isPlayable(_ t: Peek.Track) -> Bool {
        t.container != "sctrk" && !t.file.lowercased().hasSuffix(".sctrk")
    }

    static func isAudio(_ kind: String) -> Bool {
        TrackKind(rawValue: kind)?.isAudio ?? false
    }

    static func load(projectDir: String) throws -> AddYourselfClip {
        let dir = URL(fileURLWithPath: projectDir, isDirectory: true)
        let p: Peek
        do {
            let data = try Data(contentsOf: dir.appendingPathComponent("project.json"))
            p = try JSONDecoder().decode(Peek.self, from: data)
        } catch {
            throw LoadError.unreadable(error.localizedDescription)
        }
        return try from(project: p, dir: dir)
    }

    static func from(project p: Peek, dir: URL) throws -> AddYourselfClip {
        guard p.state == .finalized || p.state == .recovered else { throw LoadError.notFinished }
        let tracks = p.recording.tracks
        let hasCamera = tracks.contains { $0.kind == "camera" || $0.id == RecordingTrackID.camera }
        if hasCamera { throw LoadError.alreadyHasCamera }
        let main =
            tracks.first { $0.id == RecordingTrackID.main && $0.kind == "screen" }
            ?? tracks.first { $0.kind == "screen" }
        guard let main else { throw LoadError.noVideo }
        guard isPlayable(main) else { throw LoadError.notPlayable }
        let audio = tracks.filter { isAudio($0.kind) && isPlayable($0) }
        let duration =
            main.duration_ns ?? p.recording.stop_host_ns.map { $0 - p.recording.start_host_ns } ?? 0
        guard duration > 0 else { throw LoadError.noVideo }
        return AddYourselfClip(
            projectDir: dir, title: p.title, videoURL: dir.appendingPathComponent(main.file),
            audioURLs: audio.map { dir.appendingPathComponent($0.file) }, durationNs: duration,
            hasCamera: hasCamera, hasMicrophone: tracks.contains { $0.kind == "mic" })
    }
}
