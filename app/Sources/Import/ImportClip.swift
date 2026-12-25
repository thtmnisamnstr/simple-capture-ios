import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

/// What the user said they picked in the Import sheet (docs/PLAN.md D.8). It picks the G.1 row
/// unless Photos says otherwise (`ImportClassifier`).
nonisolated enum ImportKind: String, Sendable, CaseIterable, Equatable {
    case screenRecording = "screen_recording"
    case video

    var recordingCase: RecordingCase {
        switch self {
        case .screenRecording: .importScreenRecording
        case .video: .importVideo
        }
    }

    /// The new project's title (its folder is `<date> <title>.sc`).
    var projectTitle: String {
        switch self {
        case .screenRecording: "Screen recording"
        case .video: "Video"
        }
    }
}

nonisolated enum ImportError: LocalizedError, Equatable {
    case cancelled
    case noVideo
    /// The file isn't a movie AVFoundation opens. Reading that stops midway is `failed`: iOS also
    /// stops it when the app leaves the screen.
    case unreadable(String)
    case notEnoughSpace(neededBytes: Int64)
    case interrupted
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            "The import was cancelled."
        case .noVideo:
            "This item has no video to import."
        case .unreadable(let why):
            "This video can't be read. \(why)"
        case .notEnoughSpace(let needed):
            "There isn't enough free space to import this clip. Free up "
                + ByteCountFormatter.string(fromByteCount: needed, countStyle: .file) + " and try again."
        case .interrupted:
            "The import stopped because simple-capture left the screen. Try again and keep the app open "
                + "until it finishes."
        case .failed(let why):
            "The clip could not be imported. \(why)"
        }
    }
}

/// The facts about a picked clip that the import needs, read with AVFoundation.
nonisolated struct ImportClipInfo: Equatable, Sendable {
    /// Encoded (stored) picture size, before the clip's rotation.
    var naturalWidth: Int
    var naturalHeight: Int
    var preferredTransform: CGAffineTransform
    /// The upright output size (even numbers) and the transform that draws the stored picture
    /// into it.
    var width: Int
    var height: Int
    var renderTransform: CGAffineTransform
    var fps: Int
    /// The video track's end time: the project's length.
    var durationNs: Int64
    var audioTrackCount: Int
    var isHDR: Bool

    var hasAudio: Bool { audioTrackCount > 0 }

    /// Output frame rates are whole numbers from 1 to 60. Slow-motion and 120 Hz clips come out
    /// at 60, which is what they play at; a missing rate means 30.
    static let maxFps = 60
    /// The long side of the output is at most this many pixels (4K UHD).
    static let maxLongSide = 3840

    /// The size of the re-encoded tracks: HEVC at the recorder's bitrate plus 48 kHz stereo AAC.
    var estimatedBytes: Int64 {
        let seconds = Double(durationNs) / 1e9
        var bitsPerSecond = TrackWriter.videoBitrate(width: width, height: height, fps: fps)
        if hasAudio {
            bitsPerSecond += Double(
                TrackWriter.aacBitrate(sampleRate: ImportClipInfo.audioSampleRate, channels: 2))
        }
        return Int64(bitsPerSecond * seconds / 8)
    }

    static let audioSampleRate = 48_000
    static let audioChannels = 2

    static func outputFps(nominal: Float) -> Int {
        guard nominal.isFinite, nominal > 0 else { return 30 }
        return min(max(Int(nominal.rounded()), 1), maxFps)
    }

    /// The upright size and the transform that maps the stored picture onto it: the clip's
    /// `preferredTransform` moved so the rotated picture starts at the origin, then scaled down
    /// when its long side exceeds `maxLongSide`. Sizes are rounded down to even numbers (4:2:0).
    static func upright(natural: CGSize, preferredTransform t: CGAffineTransform)
        -> (width: Int, height: Int, transform: CGAffineTransform)
    {
        let box = CGRect(origin: .zero, size: natural).applying(t)
        var transform = t.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        var w = abs(box.width)
        var h = abs(box.height)
        let long = max(w, h)
        if long > CGFloat(maxLongSide) {
            let s = CGFloat(maxLongSide) / long
            transform = transform.concatenating(CGAffineTransform(scaleX: s, y: s))
            w *= s
            h *= s
        }
        func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }
        return (even(w), even(h), transform)
    }

    static func probe(_ url: URL) async throws -> ImportClipInfo {
        let asset = AVURLAsset(url: url)
        let videoTracks: [AVAssetTrack]
        let audioTracks: [AVAssetTrack]
        do {
            videoTracks = try await asset.loadTracks(withMediaType: .video)
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw ImportError.unreadable(error.localizedDescription)
        }
        guard let track = videoTracks.first else { throw ImportError.noVideo }
        do {
            let (natural, transform, nominal, range, characteristics) = try await track.load(
                .naturalSize, .preferredTransform, .nominalFrameRate, .timeRange, .mediaCharacteristics)
            guard natural.width > 0, natural.height > 0 else { throw ImportError.noVideo }
            let end = HostTime.ns(range.end)
            guard end > 0 else { throw ImportError.noVideo }
            let up = upright(natural: natural, preferredTransform: transform)
            return ImportClipInfo(
                naturalWidth: Int(natural.width), naturalHeight: Int(natural.height),
                preferredTransform: transform, width: up.width, height: up.height,
                renderTransform: up.transform, fps: outputFps(nominal: nominal), durationNs: end,
                audioTrackCount: audioTracks.count,
                isHDR: characteristics.contains(.containsHDRVideo))
        } catch let e as ImportError {
            throw e
        } catch {
            throw ImportError.unreadable(error.localizedDescription)
        }
    }

    /// The `recording_begin` spec for this clip (docs/FFI_RECORDING.md, G.1 import rows).
    func spec(kind: ImportKind) -> RecordingSpec {
        var tracks = [
            RecordingTrackSpec(
                id: RecordingTrackID.main, kind: .screen,
                video: RecordingVideoSpec(width: width, height: height, fps: fps), audio: nil)
        ]
        if hasAudio {
            tracks.append(
                RecordingTrackSpec(
                    id: RecordingTrackID.deviceAudio, kind: .deviceAudio, video: nil,
                    audio: RecordingAudioSpec(
                        sampleRate: Self.audioSampleRate, channels: Self.audioChannels)))
        }
        return RecordingSpec(
            title: kind.projectTitle, recordingCase: kind.recordingCase, tracks: tracks, device: nil)
    }
}
