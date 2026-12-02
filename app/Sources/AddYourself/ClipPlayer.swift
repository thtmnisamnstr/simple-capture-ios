import AVFoundation
import SwiftUI
import UIKit

/// Plays a project's main video with its sound for "Add yourself afterward", started at an
/// exact host time (G.3: `AVPlayer.setRate(1, time: .zero, atHostTime: T)`).
///
/// The project's tracks are separate files (`tracks/screen-000.mov`, `tracks/mic.mov`, …) whose
/// file time is recording time, so each is inserted into one `AVMutableComposition` at its own
/// start time.
final class ClipPlayer {
    let player = AVPlayer()

    var isMuted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    static func composition(for clip: AddYourselfClip) async throws -> AVMutableComposition {
        let comp = AVMutableComposition()
        let videoAsset = AVURLAsset(url: clip.videoURL)
        guard let vt = try await videoAsset.loadTracks(withMediaType: .video).first,
            let dest = comp.addMutableTrack(
                withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CaptureError.message("The project's video file has no picture.") }
        let range = try await vt.load(.timeRange)
        try dest.insertTimeRange(range, of: vt, at: range.start)
        for url in clip.audioURLs {
            let asset = AVURLAsset(url: url)
            guard let at = try? await asset.loadTracks(withMediaType: .audio).first,
                let r = try? await at.load(.timeRange), r.duration > .zero,
                let track = comp.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            try? track.insertTimeRange(r, of: at, at: r.start)
        }
        return comp
    }

    /// Loads the clip and waits until it can start without stalling.
    func load(_ clip: AddYourselfClip) async throws {
        let item = AVPlayerItem(asset: try await Self.composition(for: clip))
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        player.replaceCurrentItem(with: item)
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while item.status == .unknown, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard item.status == .readyToPlay else {
            if let e = item.error { throw e }
            throw CaptureError.message(
                item.status == .unknown
                    ? "The project's video took too long to load." : "The project's video can't be played.")
        }
        _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            player.preroll(atRate: 1) { done in cont.resume(returning: done) }
        }
    }

    /// Starts the clip from its beginning at host time `hostNs`.
    func start(atHostNs hostNs: Int64) {
        player.setRate(1, time: .zero, atHostTime: HostTime.cmTime(ns: hostNs))
    }

    func stop() {
        player.pause()
    }
}

/// The clip, drawn by an `AVPlayerLayer`.
struct ClipPlayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Your clip"
        v.accessibilityIdentifier = "add-yourself-clip"
        return v
    }

    func updateUIView(_ uiView: LayerView, context: Context) {
        if uiView.playerLayer.player !== player { uiView.playerLayer.player = player }
    }
}

/// The front camera preview bubble (a capture session's preview layer, mirrored like a mirror).
struct CameraBubbleView: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.videoGravity = .resizeAspectFill
        v.previewLayer.session = session
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Front camera preview"
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
