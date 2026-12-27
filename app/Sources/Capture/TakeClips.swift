import Foundation

/// The clips of one take (iOS ADR-113), in recording time: every stretch between Record or
/// Resume and Pause or Stop is one, and plays at the speed chosen when it began. The files hold
/// everything that was recorded; `recording_finish` is told which clips to put on the timeline.
nonisolated struct TakeClips: Equatable, Sendable {
    struct Clip: Equatable, Sendable {
        var startNs: Int64
        /// nil while it records.
        var endNs: Int64?
        var speed: Speed

        func playsNs(atRecNs now: Int64) -> Int64 {
            speed.shorten(max(0, (endNs ?? now) - startNs))
        }
    }

    /// With less than this left of the limit there is no room for another clip.
    static let leastRoomNs: Int64 = 50_000_000

    private(set) var clips: [Clip] = []
    /// The speed of the next clip.
    var speed = Speed.one
    /// The longest the clips may play together.
    var limitNs: Int64?
    private(set) var removedAny = false
    private var awaitsFrame = false

    private var isOpen: Bool { clips.last.map { $0.endNs == nil } ?? false }

    mutating func begin(atRecNs rec: Int64) {
        guard !isOpen else { return }
        clips.append(Clip(startNs: rec, endNs: nil, speed: speed))
        awaitsFrame = true
    }

    /// A main-video frame at `rec`. A clip starts with its own first frame: until then the file
    /// still shows the last frame of the clip before it.
    mutating func frame(atRecNs rec: Int64) {
        guard awaitsFrame, let i = clips.indices.last, rec >= clips[i].startNs,
            rec < clips[i].endNs ?? .max
        else { return }
        clips[i].startNs = rec
        awaitsFrame = false
    }

    mutating func end(atRecNs rec: Int64) {
        guard isOpen, let i = clips.indices.last else { return }
        clips[i].endNs = max(rec, clips[i].startNs)
    }

    /// Takes the last clip off, once it has ended.
    mutating func removeLast() {
        guard !clips.isEmpty, !isOpen else { return }
        clips.removeLast()
        removedAny = true
    }

    /// How long the clips play, the open one up to `now`.
    func playsNs(atRecNs now: Int64) -> Int64 {
        clips.reduce(0) { $0 + $1.playsNs(atRecNs: now) }
    }

    /// The recording time at which the open clip fills the limit.
    var fullAtRecNs: Int64? {
        guard let limitNs, isOpen, let open = clips.last else { return nil }
        let left = max(0, limitNs - clips.dropLast().reduce(0) { $0 + $1.playsNs(atRecNs: 0) })
        return open.startNs + TimelineMath.scaled(left, Int64(open.speed.num), Int64(open.speed.den))
    }

    /// No room for another clip.
    var isFull: Bool {
        guard let limitNs, !isOpen else { return false }
        return limitNs - playsNs(atRecNs: 0) < Self.leastRoomNs
    }

    /// What `recording_finish` is told, or nil when the take is simply all of it.
    var result: [RecordingClip]? {
        if clips.count == 1, !removedAny, clips[0].speed == .one { return nil }
        return clips.map {
            RecordingClip(startRecNs: $0.startNs, endRecNs: $0.endNs ?? $0.startNs, speed: $0.speed)
        }
    }
}
