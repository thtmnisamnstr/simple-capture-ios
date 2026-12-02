import AVFoundation
import CoreMedia
import Foundation

/// Lab item "Export" (docs/PLAN.md M0.10, spike S9): a demo project through the real engine
/// `ExportRun` and `VideoExportWriter` into an H.264 MP4, checked with `AVURLAsset`, with the
/// speed measured. The Lab screen shows `report.lines` and a large PASS or FAIL; the owner runs
/// it on a device at the M0 gate, where the pass bar includes at least 1× real time.
@MainActor
enum ExportLabProbe {
    struct Report: Sendable {
        var passed: Bool
        var lines: [String]
        /// Seconds of video written per second of wall time.
        var speed: Double
    }

    /// `seconds` of demo footage (1280×720 at 30 fps with a click track). `pauses` pauses
    /// and resumes the writer that many times part-way, as leaving the app would.
    static func run(client: EngineClient, tmp: URL, seconds: Int = 10, pauses: Int = 0) async -> Report {
        var lines: [String] = []
        var ok = true
        func check(_ condition: Bool, _ text: String) {
            lines.append("\(condition ? "ok" : "FAIL") \(text)")
            ok = ok && condition
        }
        do {
            let args = try EngineJSON.args(["seconds": seconds, "title": "Lab Export"])
            let item = try EngineJSON.decode(
                LibraryItem.self, from: try await client.appRaw("debug_make_demo", argsJSON: args))
            let backend = EngineExportBackend(client: client, projectDir: item.dir)
            _ = try await backend.loadOptions()
            let settings = ExportChoices.defaults(for: .mp4)
            let estimate = try await backend.estimate(settings)
            let url = tmp.appendingPathComponent("lab-export.mp4")
            try? FileManager.default.removeItem(at: url)
            let source = try await backend.startExport(settings, outURL: url)
            let info = source.info()
            let started = Date()
            var held: (any ExportWriting)?
            let result: Result<URL, ExportWriterError> = await withCheckedContinuation { done in
                let writer = ExportWriters.make(
                    source: source, outputURL: url,
                    audioBitrate: ExportChoices.audioBitrate(settings, durationNs: estimate.duration_ns),
                    completion: { done.resume(returning: $0) })
                held = writer
                writer.start()
                if pauses > 0 {
                    Task.detached {
                        for _ in 0..<pauses {
                            try? await Task.sleep(for: .milliseconds(400))
                            writer.pause()
                            try? await Task.sleep(for: .milliseconds(200))
                            writer.resume()
                        }
                    }
                }
            }
            let wall = Date().timeIntervalSince(started)
            withExtendedLifetime(held) {}
            let planned = Double(info.frames) / Double(max(1, info.fps))
            let speed = wall > 0 ? planned / wall : 0
            check((try? result.get()) == url, "writer finished: \(String(describing: result))")
            let asset = AVURLAsset(url: url)
            if let video = try await asset.loadTracks(withMediaType: .video).first {
                let (formats, size, range) = try await video.load(
                    .formatDescriptions, .naturalSize, .timeRange)
                let codec = formats.first.map(CMFormatDescriptionGetMediaSubType)
                check(codec == kCMVideoCodecType_H264, "one avc1 track")
                check(
                    Int(size.width) == Int(info.width) && Int(size.height) == Int(info.height),
                    "size \(Int(size.width))×\(Int(size.height)), planned \(info.width)×\(info.height)")
                check(
                    abs(range.duration.seconds - planned) <= 1 / Double(max(1, info.fps)),
                    String(format: "duration %.3f s, planned %.3f s", range.duration.seconds, planned))
                if let audio = try await asset.loadTracks(withMediaType: .audio).first {
                    let (aFormats, aRange) = try await audio.load(.formatDescriptions, .timeRange)
                    let asbd = aFormats.first.flatMap {
                        CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee
                    }
                    check(
                        asbd?.mFormatID == kAudioFormatMPEG4AAC && asbd?.mSampleRate == 48_000
                            && asbd?.mChannelsPerFrame == 2, "AAC 48 kHz stereo")
                    check(
                        abs(aRange.duration.seconds - range.duration.seconds) <= 0.021,
                        String(
                            format: "audio within %.0f ms of video",
                            abs(aRange.duration.seconds - range.duration.seconds) * 1000))
                } else {
                    check(false, "an audio track")
                }
            } else {
                check(false, "a video track")
            }
            lines.append(String(format: "speed %.2f× real time (%.1f s for %.1f s)", speed, wall, planned))
            try? FileManager.default.removeItem(at: url)
            await backend.close()
            return Report(passed: ok, lines: lines, speed: speed)
        } catch {
            lines.append("FAIL \(ExportSheetModel.describe(error))")
            return Report(passed: false, lines: lines, speed: 0)
        }
    }
}
