#if DEBUG
    import AVFoundation
    import CoreMedia
    import CoreVideo
    import Darwin
    import EngineFFI
    import Foundation

    /// What a Lab runner needs: the one `EngineClient`, the app's folders, quick mode, and a
    /// status line for the screen.
    nonisolated struct LabContext: Sendable {
        var client: EngineClient
        var paths: AppPaths
        var quick: Bool
        var status: @Sendable (String) -> Void = { _ in }
    }

    nonisolated struct LabError: LocalizedError {
        var text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    /// The Lab items that need no view and no main-actor events (docs/PLAN.md M0.6, M0.10 to
    /// M0.12). Each returns the checks of `LabCriteria`; an error thrown is reported as FAIL.
    nonisolated enum LabRunners {
        static var isSimulator: Bool {
            #if targetEnvironment(simulator)
                true
            #else
                false
            #endif
        }

        // MARK: Text (M0.6)

        static func text(_ ctx: LabContext) async throws -> LabEvaluation {
            ctx.status("Rendering text with the bundled fonts")
            let fonts = ctx.paths.fonts.path
            let s = try await Task.detached { try textSmoke(fontsDir: fonts) }.value
            return LabCriteria.text(
                .init(
                    freetype: s.freetype, unresolved: s.unresolved, latinInk: s.latinInk,
                    emojiColorful: s.emojiColorful))
        }

        // MARK: Demo projects

        /// A `debug_make_demo` project; `cleanup` closes the editor and deletes it.
        static func makeDemo(_ ctx: LabContext, seconds: Int, title: String, sctrk: Bool) async throws
            -> ProjectSummary
        {
            ctx.status("Making a \(seconds) s demo project")
            return try await ctx.client.appDecoded(
                "debug_make_demo", ["seconds": seconds, "title": title, "sctrk": sctrk],
                as: ProjectSummary.self)
        }

        static func cleanup(_ ctx: LabContext, _ demo: ProjectSummary?) async {
            await ctx.client.closeEditor()
            if let demo {
                _ = try? await ctx.client.app("library_trash", ["name": demo.folderName])
            }
        }

        // MARK: Export (M0.10)

        static func export(_ ctx: LabContext) async throws -> LabEvaluation {
            let seconds = ctx.quick ? 6 : 20
            let demo = try await makeDemo(ctx, seconds: seconds, title: "Lab export", sctrk: false)
            let out = ctx.paths.tmp.appendingPathComponent("lab-export.mp4")
            do {
                let e = try await exportDemo(ctx, demo: demo, out: out)
                try? FileManager.default.removeItem(at: out)
                await cleanup(ctx, demo)
                return e
            } catch {
                try? FileManager.default.removeItem(at: out)
                await cleanup(ctx, demo)
                throw error
            }
        }

        /// 1080p30 H.264 on a device (the M0.10 gate size); the demo's own 720p in the simulator.
        static func exportSettings() -> ExportSettings {
            var s = ExportSettings.forFormat(.mp4)
            s.fps = 30
            if isSimulator {
                s.size = .original
            } else {
                s.size = .long(1920)
                s.upscale = true
            }
            return s
        }

        private static func exportDemo(_ ctx: LabContext, demo: ProjectSummary, out: URL) async throws
            -> LabEvaluation
        {
            try? FileManager.default.removeItem(at: out)
            _ = try await ctx.client.openEditor(dir: demo.dir)
            let json = String(decoding: try JSONEncoder().encode(exportSettings()), as: UTF8.self)
            let run = try await ctx.client.startExport(settingsJSON: json, outPath: out.path)
            let source = ExportRunSource(run)
            let info = source.info()
            ctx.status("Exporting \(info.width)×\(info.height) at \(info.fps) fps")
            let (stream, cont) = AsyncStream<Result<URL, ExportWriterError>>.makeStream()
            let status = ctx.status
            let t0 = DispatchTime.now().uptimeNanoseconds
            let writer = ExportWriters.make(
                source: source, outputURL: out,
                progress: { p in status("Exporting: frame \(p.framesDone) of \(p.framesTotal)") },
                completion: { r in
                    cont.yield(r)
                    cont.finish()
                })
            writer.start()
            var result: Result<URL, ExportWriterError> = .failure(.cancelled)
            for await r in stream {
                result = r
                break
            }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
            withExtendedLifetime(writer) {}
            let url = try result.get()
            ctx.status("Checking the file")
            var facts = try await inspect(url)
            facts.plannedWidth = Int(info.width)
            facts.plannedHeight = Int(info.height)
            facts.plannedFps = Int(info.fps)
            facts.plannedFrames = Int(info.frames)
            facts.plannedAudio = info.hasAudio
            facts.elapsedSeconds = elapsed
            return LabCriteria.export(facts)
        }

        static func fourCC(_ code: FourCharCode) -> String {
            let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }

        /// What AVFoundation says about an exported file (planned values left at zero).
        static func inspect(_ url: URL) async throws -> LabCriteria.Export {
            let asset = AVURLAsset(url: url)
            let videos = try await asset.loadTracks(withMediaType: .video)
            let audios = try await asset.loadTracks(withMediaType: .audio)
            var x = LabCriteria.Export(
                plannedWidth: 0, plannedHeight: 0, plannedFps: 0, plannedFrames: 0, plannedAudio: false,
                videoTracks: videos.count, codec: "none", width: 0, height: 0, nominalFps: 0,
                videoSeconds: 0, primaries: nil, transfer: nil, matrix: nil, audioTracks: audios.count,
                audioFormat: nil, sampleRate: 0, channels: 0, audioGapMs: .infinity, elapsedSeconds: 0)
            var videoEnd = 0.0
            if let v = videos.first {
                let (size, fps, range, formats) = try await v.load(
                    .naturalSize, .nominalFrameRate, .timeRange, .formatDescriptions)
                x.width = Int(size.width.rounded())
                x.height = Int(size.height.rounded())
                x.nominalFps = Double(fps)
                x.videoSeconds = range.duration.seconds
                videoEnd = range.end.seconds
                if let fd = formats.first {
                    x.codec = fourCC(CMFormatDescriptionGetMediaSubType(fd))
                    func ext(_ key: CFString) -> String? {
                        CMFormatDescriptionGetExtension(fd, extensionKey: key) as? String
                    }
                    x.primaries = ext(kCMFormatDescriptionExtension_ColorPrimaries)
                    x.transfer = ext(kCMFormatDescriptionExtension_TransferFunction)
                    x.matrix = ext(kCMFormatDescriptionExtension_YCbCrMatrix)
                }
            }
            if let a = audios.first {
                let (range, formats) = try await a.load(.timeRange, .formatDescriptions)
                if let fd = formats.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd) {
                    let d = asbd.pointee
                    x.audioFormat = d.mFormatID == kAudioFormatMPEG4AAC ? "aac" : fourCC(d.mFormatID)
                    x.sampleRate = d.mSampleRate
                    x.channels = Int(d.mChannelsPerFrame)
                }
                x.audioGapMs = abs(range.end.seconds - videoEnd) * 1000
            }
            return x
        }

        // MARK: Decode (M0.11)

        static let decodeFps = 30
        static let decodeSeconds = 10

        static func decodeSize() -> (width: Int, height: Int) {
            isSimulator ? (640, 360) : (1920, 1080)
        }

        static func decode(_ ctx: LabContext) async throws -> LabEvaluation {
            let (w, h) = decodeSize()
            let frames = decodeFps * decodeSeconds
            let url = ctx.paths.tmp.appendingPathComponent("lab-decode.mov")
            defer { try? FileManager.default.removeItem(at: url) }
            ctx.status("Writing a \(decodeSeconds) s \(h)p HEVC clip")
            try await writeClip(url: url, width: w, height: h, fps: decodeFps, frames: frames)
            ctx.status("Decoding with the engine's decoder")
            let sampler = LabMemorySampler()
            sampler.start()
            let path = url.path
            let d = try await Task.detached { try labDecode(path: path) }.value
            let memory = sampler.stop()
            return LabCriteria.decode(
                .init(
                    expectedFrames: frames, frames: Int(d.frames), width: Int(d.width), height: Int(d.height),
                    seconds: Double(d.elapsedNs) / 1e9, peakMemoryMB: memory.map { $0.peak / 1_048_576 },
                    memoryGrowthMB: memory.map { ($0.peak - $0.baseline) / 1_048_576 }))
        }

        /// A clip of synthetic frames (`SyntheticFrameCode`) through the recording `TrackWriter`
        /// (HEVC 8-bit, BT.709), appended as fast as the writer takes them.
        static func writeClip(url: URL, width: Int, height: Int, fps: Int, frames: Int) async throws {
            try await Task.detached {
                let writer = try TrackWriter(url: url, media: .video(width: width, height: height, fps: fps))
                let pool = try SampleBuffers.pool420v(width: width, height: height)
                let frameNs = Int64(1_000_000_000) / Int64(fps)
                for i in 0..<frames {
                    var made: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &made)
                    guard let pb = made else { throw LabError("no pixel buffer for frame \(i)") }
                    SyntheticFrameCode.fill(pb, index: i)
                    SampleBuffers.tagBT709(pb)
                    let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
                    while !writer.isReadyForMoreMediaData {
                        if DispatchTime.now().uptimeNanoseconds > deadline {
                            writer.cancel()
                            throw LabError("the clip writer stayed busy at frame \(i)")
                        }
                        try await Task.sleep(for: .milliseconds(1))
                    }
                    switch writer.appendVideo(pb, recNs: Int64(i) * frameNs) {
                    case .written: break
                    case .dropped:
                        writer.cancel()
                        throw LabError("the clip writer dropped frame \(i)")
                    case .failed(let why):
                        writer.cancel()
                        throw LabError(why)
                    }
                }
                _ = try await writer.finish()
            }.value
        }

        // MARK: Two cameras (M0.12)

        static func twoCameras(_ ctx: LabContext) async throws -> LabEvaluation {
            if isSimulator {
                return .needsDevice("Needs a device: the simulator has no cameras.")
            }
            guard await AVCaptureDevice.requestAccess(for: .video),
                await AVCaptureDevice.requestAccess(for: .audio)
            else {
                return .failed("Camera or microphone access is off. Turn it on in Settings › simple-capture.")
            }
            guard CameraCaptureSource.isMultiCamSupported else {
                return .failed("This device cannot record two cameras at once.")
            }
            let seconds = ctx.quick ? 10 : 60
            let source = CameraCaptureSource(options: .init(mode: .both, microphone: true, fps: 30))
            let recorder = Recorder(
                source: source, backend: EngineRecordingBackend(client: ctx.client), title: "Lab two cameras")
            ctx.status("Starting the cameras")
            try await recorder.start()
            let cost = source.hardwareCost
            var worst = ProcessInfo.processInfo.thermalState.rawValue
            let t0 = DispatchTime.now().uptimeNanoseconds
            for s in 1...seconds {
                try? await Task.sleep(for: .seconds(1))
                worst = max(worst, ProcessInfo.processInfo.thermalState.rawValue)
                if case .recording = recorder.state {
                    ctx.status("Recording: \(s) of \(seconds) s")
                } else {
                    break
                }
            }
            let recorded = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
            ctx.status("Finishing the take")
            let summary = try await recorder.stop()
            let result = recorder.lastResult
            var tracks: [LabCriteria.CameraTrack] = []
            let dir = URL(fileURLWithPath: summary.dir).appendingPathComponent("tracks")
            let files =
                (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let id = file.deletingPathExtension().lastPathComponent
                let asset = AVURLAsset(url: file)
                let duration = (try? await asset.load(.duration))?.seconds ?? 0
                let isVideo = !((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty
                let r = result?.tracks[id]
                tracks.append(
                    .init(
                        id: id, isVideo: isVideo, seconds: duration, frames: r?.frames ?? 0,
                        dropped: r?.dropped ?? 0))
            }
            _ = try? await ctx.client.app(
                "library_trash", ["name": (summary.dir as NSString).lastPathComponent])
            if let stopped = recorder.stopMessage {
                var e = LabCriteria.twoCameras(
                    .init(hardwareCost: cost, tracks: tracks, thermalState: worst, seconds: recorded))
                e.forced = (.fail, stopped)
                return e
            }
            return LabCriteria.twoCameras(
                .init(hardwareCost: cost, tracks: tracks, thermalState: worst, seconds: recorded))
        }
    }

    /// Samples the app's memory footprint every 50 ms on its own queue.
    nonisolated final class LabMemorySampler: @unchecked Sendable {
        private let queue = DispatchQueue(label: "simple-capture.lab.memory")
        private var timer: DispatchSourceTimer?
        private var baseline = 0.0
        private var peak = 0.0

        static func footprint() -> Double? {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return kr == KERN_SUCCESS ? Double(info.phys_footprint) : nil
        }

        func start() {
            queue.sync {
                baseline = Self.footprint() ?? 0
                peak = baseline
                let t = DispatchSource.makeTimerSource(queue: queue)
                t.schedule(deadline: .now(), repeating: .milliseconds(50))
                t.setEventHandler { [weak self] in
                    guard let self, let now = Self.footprint() else { return }
                    self.peak = max(self.peak, now)
                }
                t.resume()
                timer = t
            }
        }

        /// Bytes: (before, highest while running); nil when the footprint is unknown.
        func stop() -> (baseline: Double, peak: Double)? {
            queue.sync {
                timer?.cancel()
                timer = nil
                if let now = Self.footprint() { peak = max(peak, now) }
                return baseline > 0 ? (baseline, peak) : nil
            }
        }
    }
#endif
