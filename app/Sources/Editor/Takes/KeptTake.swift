import AVFoundation
import Foundation

/// A recording of the camera that is not in its project yet (desktop ADR-097, iOS ADR-094): its
/// files and `take.json` in a folder of their own in the project's `.takes/`. Written before the
/// first frame, so a take cut off by a crash is offered in the editor like one that could not be
/// added.
nonisolated struct KeptTake: Equatable, Sendable {
    struct Note: Codable, Equatable, Sendable {
        /// A camera take recorded in the editor.
        var take: TakeSpec?
        /// "Add yourself afterward".
        var tracks: AddTracksSpec?
        var voice: VoiceSpec?
        /// False until the files are closed; lengths are then measured from the files.
        var finished: Bool

        /// The file without which there is nothing to add.
        var mainFile: String {
            voice == nil ? AddYourselfRecorder.cameraFileName : AddYourselfRecorder.micFileName
        }
    }

    static let folderName = ".takes"
    static let noteName = "take.json"

    var folder: URL
    var note: Note

    /// Where a new take for the project in `projectDir` is recorded.
    static func newFolder(in projectDir: String) -> URL {
        URL(fileURLWithPath: projectDir).appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    init(folder: URL, note: Note) {
        self.folder = folder
        self.note = note
    }

    private init?(folder: URL) {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.noteName)),
            let note = try? JSONDecoder().decode(Note.self, from: data),
            note.take != nil || note.tracks != nil || note.voice != nil,
            Self.size(folder.appendingPathComponent(note.mainFile)) > 0
        else { return nil }
        self.init(folder: folder, note: note)
    }

    private static func size(_ file: URL) -> Int {
        (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    func save() throws {
        try JSONEncoder().encode(note)
            .write(to: folder.appendingPathComponent(Self.noteName), options: .atomic)
    }

    func delete() { try? FileManager.default.removeItem(at: folder) }

    /// The oldest take waiting in `projectDir`. Call it only while nothing records there:
    /// folders without a usable take (one that ended during the countdown) are removed.
    static func first(in projectDir: String) -> KeptTake? {
        let root = URL(fileURLWithPath: projectDir).appendingPathComponent(folderName, isDirectory: true)
        let folders =
            (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let takes = folders.compactMap { folder -> (KeptTake, Date)? in
            guard let take = KeptTake(folder: folder) else {
                try? FileManager.default.removeItem(at: folder)
                return nil
            }
            let made = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate
            return (take, made ?? .distantPast)
        }
        if takes.isEmpty { try? FileManager.default.removeItem(at: root) }
        return takes.min { $0.1 < $1.1 }?.0
    }

    /// The note with the files' paths where the folder is now and, for a take that was cut off,
    /// the lengths its files have.
    func ready() async throws -> Note {
        var n = KeptTake(folder: folder)?.note ?? note
        let main = folder.appendingPathComponent(n.mainFile)
        var recordedNs: Int64?
        if !n.finished {
            guard let d = try? await AVURLAsset(url: main).load(.duration), d.seconds > 0 else {
                throw CaptureError.message("Nothing was recorded.")
            }
            recordedNs = Int64(d.seconds * 1e9)
        }
        func here(_ t: AddTracksTrack) -> AddTracksTrack? {
            var t = t
            let file = folder.appendingPathComponent(URL(fileURLWithPath: t.file).lastPathComponent)
            guard Self.size(file) > 0 else { return nil }
            t.file = file.path
            if let recordedNs, t.frames == 0 { t.frames = max(recordedNs * 30 / 1_000_000_000, 1) }
            return t
        }
        if var take = n.take {
            guard let camera = here(take.camera) else { throw CaptureError.message("Nothing was recorded.") }
            take.camera = camera
            take.mic = take.mic.flatMap(here)
            if let recordedNs { take.endRecNs = min(take.endRecNs, recordedNs) }
            n.take = take
        }
        if var voice = n.voice {
            guard let mic = here(voice.mic) else { throw CaptureError.message("Nothing was recorded.") }
            voice.mic = mic
            n.voice = voice
        }
        if var spec = n.tracks {
            spec.tracks = spec.tracks.compactMap(here)
            n.tracks = spec
        }
        return n
    }

    /// What the editor says about it.
    var message: String {
        if let take = note.take {
            return "A camera take recorded at \(TimelineMath.formatTime(take.atTlNs)) isn’t in the video yet."
        }
        if let voice = note.voice {
            return "A voice-over recorded at \(TimelineMath.formatTime(voice.atTlNs)) isn’t in the video yet."
        }
        return "A recording of you isn’t in the video yet."
    }
}
