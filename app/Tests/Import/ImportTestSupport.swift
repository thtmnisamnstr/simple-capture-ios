import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
import VideoToolbox

@testable import SimpleCapture

/// One real engine for the import and Add Yourself tests, with its projects in a temporary
/// folder.
enum TestEngine {
    static let root: URL = {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let paths: AppPaths = {
        let fm = FileManager.default
        let p = AppPaths(
            projects: root.appendingPathComponent("Documents", isDirectory: true),
            data: root.appendingPathComponent("data", isDirectory: true),
            tmp: root.appendingPathComponent("tmp", isDirectory: true),
            fonts: Bundle.main.resourceURL!.appendingPathComponent("fonts", isDirectory: true))
        for d in [p.projects, p.data, p.tmp] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return p
    }()

    static let client: EngineClient = {
        do {
            return try EngineClient(paths: paths, appVersion: "0.1.0-test")
        } catch {
            fatalError("engine did not start: \(error)")
        }
    }()

    static func libraryItem(dir: String) async throws -> ProjectSummary? {
        let name = (dir as NSString).lastPathComponent
        return try await client.appDecoded("library_item", ["name": name], as: ProjectSummary?.self)
    }

    static func project(dir: String) throws -> ProjectV1 {
        let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("project.json"))
        return try JSONDecoder().decode(ProjectV1.self, from: data)
    }

    /// `project.json` as plain JSON (the demo project's `recording.ios` has no `kind`, which the
    /// `ProjectV1` mirror refuses).
    struct RawProject {
        let json: [String: Any]
        var recording: [String: Any] { json["recording"] as? [String: Any] ?? [:] }
        var tracks: [[String: Any]] { recording["tracks"] as? [[String: Any]] ?? [] }
        var trackIDs: [String] { tracks.compactMap { $0["id"] as? String } }
        var overlays: [Any] { (json["camera_layout"] as? [String: Any])?["overlays"] as? [Any] ?? [] }
        var audioMix: [String: Any] { json["audio_mix"] as? [String: Any] ?? [:] }
    }

    static func rawProject(dir: String) throws -> RawProject {
        let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("project.json"))
        return RawProject(json: try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]))
    }

    static func projectFolders() -> [String] {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: paths.projects.path)) ?? []
        return items.filter { $0.hasSuffix(".sc") }
    }
}

/// Clips written in the test with AVAssetWriter: the left half of every picture is bright and
/// the right half dark, so the upright orientation after import can be checked.
enum TestClips {
    struct Options {
        var width = 320
        var height = 176
        var fps = 30
        var seconds = 1.0
        var codec: AVVideoCodecType = .h264
        var transform: CGAffineTransform = .identity
        /// nil writes no audio track.
        var audio: (rate: Int, channels: Int)? = (44_100, 1)
        /// How many audio tracks carry that sound (the import mixes them all into one).
        var audioTracks = 1
        /// 10-bit HEVC tagged BT.2020 / HLG when true.
        var hdr = false
    }

    enum Made: Equatable {
        case ok
        /// HDR was asked for and the simulator could not encode 10-bit HEVC; the clip is 8-bit
        /// H.264 tagged BT.2020 / HLG instead.
        case hdrTagsOnly
    }

    static let brightY: UInt8 = 220
    static let darkY: UInt8 = 30

    static func make(_ url: URL, _ o: Options) async throws -> Made {
        do {
            try await write(url, o, tenBit: o.hdr)
            return .ok
        } catch  where o.hdr {
            var fallback = o
            fallback.codec = .h264
            try await write(url, fallback, tenBit: false)
            return .hdrTagsOnly
        }
    }

    private static func write(_ url: URL, _ o: Options, tenBit: Bool) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var video: [String: Any] = [
            AVVideoCodecKey: o.codec, AVVideoWidthKey: o.width, AVVideoHeightKey: o.height,
        ]
        if o.hdr {
            video[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
            if tenBit {
                video[AVVideoCompressionPropertiesKey] = [
                    AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String
                ]
            }
        }
        guard writer.canApply(outputSettings: video, forMediaType: .video) else {
            throw CaptureError.message("settings rejected")
        }
        let vin = AVAssetWriterInput(mediaType: .video, outputSettings: video)
        vin.expectsMediaDataInRealTime = false
        vin.transform = o.transform
        let format = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : SampleBuffers.pixelFormat420v
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vin,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: o.width,
                kCVPixelBufferHeightKey as String: o.height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
        writer.add(vin)
        var ains: [AVAssetWriterInput] = []
        var audioFormat: CMAudioFormatDescription?
        if let a = o.audio {
            for _ in 0..<max(o.audioTracks, 1) {
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Double(a.rate),
                        AVNumberOfChannelsKey: a.channels, AVEncoderBitRateKey: 64_000 * a.channels,
                    ])
                input.expectsMediaDataInRealTime = false
                writer.add(input)
                ains.append(input)
            }
            audioFormat = try SampleBuffers.floatFormat(sampleRate: a.rate, channels: a.channels)
        }
        guard writer.startWriting() else { throw writer.error ?? CaptureError.message("startWriting") }
        writer.startSession(atSourceTime: .zero)

        let frames = Int((Double(o.fps) * o.seconds).rounded())
        let audioRate = o.audio?.rate ?? 1
        let audioTotal = o.audio == nil ? 0 : Int(Double(audioRate) * o.seconds)
        let chunk = 1024
        var vi = 0
        var ai = 0
        while vi < frames || ai < audioTotal {
            let vt = Double(vi) / Double(o.fps)
            let at = Double(ai) / Double(audioRate)
            let doVideo = vi < frames && (ai >= audioTotal || vt <= at)
            for input in doVideo ? [vin] : ains {
                let deadline = Date().addingTimeInterval(60)
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed {
                        throw writer.error ?? CaptureError.message("writer failed")
                    }
                    if Date() > deadline { throw CaptureError.message("test clip writer stalled") }
                    try await Task.sleep(for: .milliseconds(2))
                }
            }
            if doVideo {
                guard let pool = adaptor.pixelBufferPool else { throw CaptureError.message("no pool") }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb)
                guard let pb else { throw CaptureError.message("no pixel buffer") }
                fill(pb, tenBit: tenBit)
                guard
                    adaptor.append(
                        pb,
                        withPresentationTime: CMTime(value: CMTimeValue(vi), timescale: CMTimeScale(o.fps)))
                else { throw writer.error ?? CaptureError.message("append video") }
                vi += 1
            } else if let audioFormat, let a = o.audio {
                let n = min(chunk, audioTotal - ai)
                let first = ai
                let sb = try SampleBuffers.pcmBuffer(
                    format: audioFormat, frames: n,
                    pts: CMTime(value: CMTimeValue(first), timescale: CMTimeScale(a.rate))
                ) { raw in
                    let out = raw.bindMemory(to: Float.self)
                    for i in 0..<n {
                        let v = Float(0.4 * sin(2 * Double.pi * 440 * Double(first + i) / Double(a.rate)))
                        for c in 0..<a.channels { out[i * a.channels + c] = v }
                    }
                }
                for ain in ains {
                    guard ain.append(sb) else { throw writer.error ?? CaptureError.message("append audio") }
                }
                ai += n
            }
        }
        vin.markAsFinished()
        ains.forEach { $0.markAsFinished() }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CaptureError.message("finishWriting") }
    }

    /// Left half bright, right half dark, grey chroma.
    static func fill(_ pb: CVPixelBuffer, tenBit: Bool) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0)
        let h = CVPixelBufferGetHeightOfPlane(pb, 0)
        if tenBit {
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0) / 2
            let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt16.self)
            for row in 0..<h {
                for x in 0..<w { y[row * stride + x] = (x < w / 2 ? 880 : 100) << 6 }
            }
            let cw = CVPixelBufferGetWidthOfPlane(pb, 1)
            let ch = CVPixelBufferGetHeightOfPlane(pb, 1)
            let cs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1) / 2
            let uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!.assumingMemoryBound(to: UInt16.self)
            for row in 0..<ch {
                for x in 0..<(cw * 2) { uv[row * cs + x] = 512 << 6 }
            }
        } else {
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<h {
                for x in 0..<w { y[row * stride + x] = x < w / 2 ? brightY : darkY }
            }
            let ch = CVPixelBufferGetHeightOfPlane(pb, 1)
            let cs = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            let uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<ch { memset(uv + row * cs, 128, cs) }
        }
    }

    /// The transform the camera app writes for a portrait clip: the stored landscape picture
    /// turned 90° clockwise.
    static func portrait(storedHeight h: Int) -> CGAffineTransform {
        CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(h), ty: 0)
    }
}

/// What an imported track file looks like to AVFoundation.
enum ImportedFile {
    struct Video {
        var codec: String
        var width: Int
        var height: Int
        var durationS: Double
        var primaries: String?
        var transfer: String?
        var matrix: String?
        /// From the `hvcC` record: profile 1 is Main (8-bit).
        var hevcProfile: Int?
        var bitDepthLuma: Int?
        var chromaFormat: Int?
        var frames: Int
    }

    static func video(_ url: URL) async throws -> Video {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let desc = try #require(try await track.load(.formatDescriptions).first)
        let dims = CMVideoFormatDescriptionGetDimensions(desc)
        func ext(_ key: CFString) -> String? {
            CMFormatDescriptionGetExtension(desc, extensionKey: key) as? String
        }
        var profile: Int?
        var depth: Int?
        var chroma: Int?
        if let atoms = CMFormatDescriptionGetExtension(
            desc, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms)
            as? [String: Any],
            let hvcc = atoms["hvcC"] as? Data, hvcc.count > 18
        {
            let b = [UInt8](hvcc)
            profile = Int(b[1] & 0x1f)
            chroma = Int(b[16] & 0x3)
            depth = Int(b[17] & 0x7) + 8
        }
        let duration = try await track.load(.timeRange).duration.seconds
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(out)
        reader.startReading()
        var frames = 0
        while let sb = out.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sb) > 0 { frames += 1 }
        }
        return Video(
            codec: CaptureTestSupport.fourCC(CMFormatDescriptionGetMediaSubType(desc)),
            width: Int(dims.width),
            height: Int(dims.height), durationS: duration,
            primaries: ext(kCMFormatDescriptionExtension_ColorPrimaries),
            transfer: ext(kCMFormatDescriptionExtension_TransferFunction),
            matrix: ext(kCMFormatDescriptionExtension_YCbCrMatrix), hevcProfile: profile, bitDepthLuma: depth,
            chromaFormat: chroma, frames: frames)
    }

    /// Mean luma of the top and bottom halves, and of the left and right halves, of the first
    /// decoded frame (decoded as 420v).
    static func halves(_ url: URL) async throws -> (top: Double, bottom: Double, left: Double, right: Double)
    {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: SampleBuffers.pixelFormat420v])
        reader.add(out)
        reader.startReading()
        let sb = try #require(out.copyNextSampleBuffer())
        let pb = try #require(CMSampleBufferGetImageBuffer(sb))
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(pb, 0)
        let h = CVPixelBufferGetHeightOfPlane(pb, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        var sums = [0.0, 0.0, 0.0, 0.0]
        var counts = [0.0, 0.0, 0.0, 0.0]
        // Stay away from the middle lines, where compression blurs the edge.
        for row in 0..<h {
            for x in 0..<w {
                let v = Double(y[row * stride + x])
                if row < h * 2 / 5 {
                    sums[0] += v
                    counts[0] += 1
                } else if row >= h * 3 / 5 {
                    sums[1] += v
                    counts[1] += 1
                }
                if x < w * 2 / 5 {
                    sums[2] += v
                    counts[2] += 1
                } else if x >= w * 3 / 5 {
                    sums[3] += v
                    counts[3] += 1
                }
            }
        }
        return (sums[0] / counts[0], sums[1] / counts[1], sums[2] / counts[2], sums[3] / counts[3])
    }
}
