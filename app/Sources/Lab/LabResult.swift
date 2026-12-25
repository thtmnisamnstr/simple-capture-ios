#if DEBUG
    import Foundation

    /// The Lab's self-tests, in "Run all" order (docs/PLAN.md M0.6, M0.8 to M0.12).
    nonisolated enum LabItemID: String, CaseIterable, Codable, Sendable, Identifiable {
        case text
        case render
        case audioClock = "audio-clock"
        case export
        case decode
        case twoCameras = "two-cameras"
        case screenCapture = "screen-capture"

        /// "Run all" leaves out the one that needs somebody to use other apps meanwhile.
        static let unattended = allCases.filter { $0 != .screenCapture }

        var id: String { rawValue }

        var title: String {
            switch self {
            case .text: "Text"
            case .render: "Render"
            case .audioClock: "Audio clock"
            case .export: "Export"
            case .decode: "Decode"
            case .twoCameras: "Two cameras"
            case .screenCapture: "Screen (iOS 27)"
            }
        }

        var milestone: String {
            switch self {
            case .text: "M0.6"
            case .render: "M0.8"
            case .audioClock: "M0.9"
            case .export: "M0.10"
            case .decode: "M0.11"
            case .twoCameras: "M0.12"
            case .screenCapture: "ADR-103"
            }
        }

        var symbol: String {
            switch self {
            case .text: "textformat"
            case .render: "square.stack.3d.up"
            case .audioClock: "metronome"
            case .export: "square.and.arrow.up"
            case .decode: "film"
            case .twoCameras: "camera.on.rectangle"
            case .screenCapture: "rectangle.dashed.badge.record"
            }
        }

        /// What the test does and when it passes.
        var detail: String {
            switch self {
            case .text:
                "Renders Latin text and a colour emoji with the bundled fonts. Passes when both have ink "
                    + "and every character found a font."
            case .render:
                "Draws a moving test pattern through the engine's compositor. Passes at 55 fps or more "
                    + "for 5 s, no frames while parked, and frames again after resuming. Rotate the device "
                    + "or leave and come back while the pattern shows."
            case .audioClock:
                "Plays a click track and compares the playhead with the wall clock for 60 s (10 s in "
                    + "quick mode). Passes within ±20 ms."
            case .export:
                "Exports a demo project to an H.264 MP4 and checks the file. Passes when the file is "
                    + "right and the export is at least as fast as real time."
            case .decode:
                "Writes a 10 s 1080p HEVC clip (smaller in the simulator) and decodes it with the "
                    + "engine's decoder. Passes at 30 fps or more."
            case .twoCameras:
                "Records the back and front cameras and the microphone for 60 s (10 s in quick mode). "
                    + "Passes with hardware cost under 1.0, under 1% dropped frames, tracks within 33 ms "
                    + "of each other and the device not hot."
            case .screenCapture:
                "Records the screen with iOS 27's own method for 2 minutes (20 s in quick mode) while you "
                    + "use other apps. Passes when pictures and sound keep coming, timed on the device's "
                    + "clock. Nothing is saved."
            }
        }
    }

    nonisolated enum LabVerdict: String, Codable, Sendable {
        case pass = "PASS"
        case fail = "FAIL"
        case needsDevice = "NEEDS A DEVICE"
    }

    /// One number a test measured. `passed` is nil for numbers shown for information only.
    nonisolated struct LabMeasurement: Codable, Equatable, Sendable, Identifiable {
        var name: String
        var value: String
        var number: Double?
        var passed: Bool?

        var id: String { name }
    }

    /// The checks of one run, before it is stamped with times.
    nonisolated struct LabEvaluation: Equatable, Sendable {
        var measurements: [LabMeasurement] = []
        /// Set for a test that cannot run here, or that stopped with an error.
        var forced: (verdict: LabVerdict, summary: String)?

        static func == (a: LabEvaluation, b: LabEvaluation) -> Bool {
            a.measurements == b.measurements && a.forced?.verdict == b.forced?.verdict
                && a.forced?.summary == b.forced?.summary
        }

        static func needsDevice(_ why: String) -> LabEvaluation {
            LabEvaluation(forced: (.needsDevice, why))
        }

        static func failed(_ why: String, keeping m: [LabMeasurement] = []) -> LabEvaluation {
            LabEvaluation(measurements: m, forced: (.fail, why))
        }

        mutating func check(_ name: String, _ value: String, number: Double? = nil, _ passed: Bool) {
            measurements.append(LabMeasurement(name: name, value: value, number: number, passed: passed))
        }

        mutating func info(_ name: String, _ value: String, number: Double? = nil) {
            measurements.append(LabMeasurement(name: name, value: value, number: number, passed: nil))
        }

        /// PASS when there is at least one check and every check passed.
        var verdict: LabVerdict {
            if let forced { return forced.verdict }
            let checks = measurements.compactMap(\.passed)
            return !checks.isEmpty && checks.allSatisfy { $0 } ? .pass : .fail
        }

        var summary: String {
            if let forced { return forced.summary }
            let failed = measurements.filter { $0.passed == false }.map(\.name)
            if measurements.allSatisfy({ $0.passed == nil }) { return "Nothing was checked." }
            return failed.isEmpty ? "Every check passed." : "Failed: \(failed.joined(separator: ", "))."
        }
    }

    /// A finished run, as shown and as written to Documents/Lab.
    nonisolated struct LabResult: Codable, Equatable, Sendable {
        var item: LabItemID
        var verdict: LabVerdict
        var summary: String
        var measurements: [LabMeasurement]
        var quick: Bool
        var startedAt: Date
        var seconds: Double

        init(item: LabItemID, evaluation: LabEvaluation, quick: Bool, startedAt: Date, seconds: Double) {
            self.item = item
            verdict = evaluation.verdict
            summary = evaluation.summary
            measurements = evaluation.measurements
            self.quick = quick
            self.startedAt = startedAt
            self.seconds = seconds
        }
    }

    // MARK: Pass criteria

    /// The pass criteria of docs/PLAN.md M0.6 to M0.12, as pure functions of what was measured.
    nonisolated enum LabCriteria {
        static let renderMinFps = 55.0
        static let renderSeconds = 5
        static let audioToleranceMs = 20.0
        static let exportMinSpeed = 1.0
        static let exportAudioToleranceMs = 21.0
        static let decodeMinFps = 30.0
        static let camerasMaxHardwareCost = 1.0
        static let camerasMaxDroppedFraction = 0.01
        static let camerasMaxSpreadMs = 33.0

        static func f1(_ v: Double) -> String { String(format: "%.1f", v) }
        static func f2(_ v: Double) -> String { String(format: "%.2f", v) }

        // Text (M0.6)

        struct Text: Equatable, Sendable {
            var freetype: Bool
            var unresolved: UInt64
            var latinInk: UInt64
            var emojiColorful: UInt64
        }

        static func text(_ t: Text) -> LabEvaluation {
            var e = LabEvaluation()
            e.check("FreeType", t.freetype ? "yes" : "no", t.freetype)
            e.check(
                "Characters without a font", "\(t.unresolved)", number: Double(t.unresolved),
                t.unresolved == 0)
            e.check("Latin ink pixels", "\(t.latinInk)", number: Double(t.latinInk), t.latinInk > 500)
            e.check(
                "Emoji colour pixels", "\(t.emojiColorful)", number: Double(t.emojiColorful),
                t.emojiColorful > 300)
            return e
        }

        // Render (M0.8)

        struct Render: Equatable, Sendable {
            /// Frames per second in each one-second window of the measurement.
            var windowFps: [Double]
            /// Frames presented between parking and resuming (must be 0).
            var framesWhileParked: UInt64
            /// Frames presented in the second after resuming.
            var framesAfterResume: UInt64
            /// Real resign-active/become-active cycles seen during the run.
            var appCycles: Int
            var error: String?
        }

        static func render(_ r: Render) -> LabEvaluation {
            var e = LabEvaluation()
            let slowest = r.windowFps.min() ?? 0
            let average = r.windowFps.isEmpty ? 0 : r.windowFps.reduce(0, +) / Double(r.windowFps.count)
            e.check(
                "Slowest second of \(renderSeconds)", "\(f1(slowest)) fps", number: slowest,
                r.windowFps.count >= renderSeconds && slowest >= renderMinFps)
            e.info("Average", "\(f1(average)) fps", number: average)
            e.check(
                "Frames while parked", "\(r.framesWhileParked)", number: Double(r.framesWhileParked),
                r.framesWhileParked == 0)
            e.check(
                "Frames after resuming", "\(r.framesAfterResume)", number: Double(r.framesAfterResume),
                r.framesAfterResume > 0)
            e.info("Leave-and-return cycles", "\(r.appCycles)", number: Double(r.appCycles))
            if let error = r.error {
                e.check("Render error", error, false)
            }
            return e
        }

        // Audio clock (M0.9)

        struct AudioClock: Equatable, Sendable {
            var seconds: Double
            var samples: Int
            /// Largest distance between the playhead and the wall clock, per-second medians.
            var maxDriftMs: Double
            /// 95th percentile of single readings around their second's median (event delivery).
            var jitterP95Ms: Double
        }

        static func audioClock(_ a: AudioClock) -> LabEvaluation {
            var e = LabEvaluation()
            let wanted = Int(a.seconds * 5)
            e.check(
                "Playhead readings", "\(a.samples)", number: Double(a.samples),
                a.samples >= max(wanted, 10))
            e.check(
                "Largest drift", "\(f1(a.maxDriftMs)) ms", number: a.maxDriftMs,
                abs(a.maxDriftMs) <= audioToleranceMs)
            e.info("Reading jitter (95th percentile)", "\(f1(a.jitterP95Ms)) ms", number: a.jitterP95Ms)
            e.info("Measured", "\(f1(a.seconds)) s", number: a.seconds)
            return e
        }

        // Export (M0.10)

        struct Export: Equatable, Sendable {
            var plannedWidth: Int
            var plannedHeight: Int
            var plannedFps: Int
            var plannedFrames: Int
            var plannedAudio: Bool
            var videoTracks: Int
            var codec: String
            var width: Int
            var height: Int
            var nominalFps: Double
            var videoSeconds: Double
            var primaries: String?
            var transfer: String?
            var matrix: String?
            var audioTracks: Int
            var audioFormat: String?
            var sampleRate: Double
            var channels: Int
            /// |end of audio − end of video|.
            var audioGapMs: Double
            var elapsedSeconds: Double
        }

        static func export(_ x: Export, judgeSpeed: Bool = runsOnDevice) -> LabEvaluation {
            var e = LabEvaluation()
            let planned = Double(x.plannedFrames) / Double(max(x.plannedFps, 1))
            let frame = 1 / Double(max(x.plannedFps, 1))
            e.check("Video tracks", "\(x.videoTracks)", number: Double(x.videoTracks), x.videoTracks == 1)
            e.check("Codec", x.codec, x.codec == "avc1")
            e.check(
                "Size", "\(x.width)×\(x.height) (planned \(x.plannedWidth)×\(x.plannedHeight))",
                x.width == x.plannedWidth && x.height == x.plannedHeight)
            e.check(
                "Frame rate", "\(f2(x.nominalFps)) fps (planned \(x.plannedFps))", number: x.nominalFps,
                abs(x.nominalFps - Double(x.plannedFps)) < 0.5)
            e.check(
                "Duration", "\(f2(x.videoSeconds)) s (planned \(f2(planned)))", number: x.videoSeconds,
                abs(x.videoSeconds - planned) <= frame + 1e-6)
            let bt709 = "ITU_R_709_2"
            e.check(
                "Colour tags",
                [x.primaries, x.transfer, x.matrix].map { $0 ?? "none" }.joined(separator: ", "),
                x.primaries == bt709 && x.transfer == bt709 && x.matrix == bt709)
            if x.plannedAudio {
                e.check(
                    "Audio", "\(x.audioFormat ?? "none") \(Int(x.sampleRate)) Hz, \(x.channels) ch",
                    x.audioTracks == 1 && x.audioFormat == "aac" && x.sampleRate == 48_000 && x.channels == 2)
                e.check(
                    "Audio end vs video end", "\(f1(x.audioGapMs)) ms", number: x.audioGapMs,
                    x.audioGapMs <= exportAudioToleranceMs)
            } else {
                e.check("Audio", "none planned", x.audioTracks == 0)
            }
            let speed = x.elapsedSeconds > 0 ? planned / x.elapsedSeconds : 0
            // docs/PLAN.md M0.10: speed is a device criterion; the simulator only proves the file.
            if judgeSpeed {
                e.check("Speed", "\(f2(speed))× real time", number: speed, speed >= exportMinSpeed)
            } else {
                e.info("Speed", "\(f2(speed))× real time (judged on a device)", number: speed)
            }
            e.info("Export time", "\(f2(x.elapsedSeconds)) s", number: x.elapsedSeconds)
            return e
        }

        /// Speed criteria are judged only on a real device (docs/PLAN.md M0.10, M0.11).
        static var runsOnDevice: Bool {
            #if targetEnvironment(simulator)
                false
            #else
                true
            #endif
        }

        // Decode (M0.11)

        struct Decode: Equatable, Sendable {
            var expectedFrames: Int
            var frames: Int
            var width: Int
            var height: Int
            var seconds: Double
            var peakMemoryMB: Double?
            var memoryGrowthMB: Double?
        }

        static func decode(_ d: Decode, judgeSpeed: Bool = runsOnDevice) -> LabEvaluation {
            var e = LabEvaluation()
            let fps = d.seconds > 0 ? Double(d.frames) / d.seconds : 0
            e.check(
                "Frames decoded", "\(d.frames) of \(d.expectedFrames)", number: Double(d.frames),
                d.frames == d.expectedFrames)
            // docs/PLAN.md M0.11: decode speed is a device criterion; the simulator proves the path.
            if judgeSpeed {
                e.check("Decode speed", "\(f1(fps)) fps", number: fps, fps >= decodeMinFps)
            } else {
                e.info("Decode speed", "\(f1(fps)) fps (judged on a device)", number: fps)
            }
            e.info("Size", "\(d.width)×\(d.height)")
            if let peak = d.peakMemoryMB { e.info("Peak memory", "\(f1(peak)) MB", number: peak) }
            if let growth = d.memoryGrowthMB { e.info("Memory growth", "\(f1(growth)) MB", number: growth) }
            return e
        }

        // Two cameras (M0.12)

        struct CameraTrack: Equatable, Sendable {
            var id: String
            var isVideo: Bool
            var seconds: Double
            var frames: Int64
            var dropped: Int64
        }

        struct TwoCameras: Equatable, Sendable {
            var hardwareCost: Double
            var tracks: [CameraTrack]
            /// `ProcessInfo.ThermalState.rawValue`, the worst seen.
            var thermalState: Int
            var seconds: Double
        }

        static func thermalName(_ raw: Int) -> String {
            switch ProcessInfo.ThermalState(rawValue: raw) {
            case .nominal: "nominal"
            case .fair: "fair"
            case .serious: "serious"
            case .critical: "critical"
            default: "unknown"
            }
        }

        static func twoCameras(_ c: TwoCameras) -> LabEvaluation {
            var e = LabEvaluation()
            let videos = c.tracks.filter(\.isVideo)
            e.check("Cameras recorded", "\(videos.count)", number: Double(videos.count), videos.count >= 2)
            e.check(
                "Hardware cost", f2(c.hardwareCost), number: c.hardwareCost,
                c.hardwareCost > 0 && c.hardwareCost < camerasMaxHardwareCost)
            for t in videos {
                let total = t.frames + t.dropped
                let fraction = total > 0 ? Double(t.dropped) / Double(total) : 1
                e.check(
                    "Dropped (\(t.id))", "\(t.dropped) of \(total) (\(f2(fraction * 100))%)",
                    number: fraction, total > 0 && fraction < camerasMaxDroppedFraction)
            }
            for t in c.tracks {
                e.info("Duration (\(t.id))", "\(String(format: "%.3f", t.seconds)) s", number: t.seconds)
            }
            let durations = c.tracks.map(\.seconds)
            let spread = ((durations.max() ?? 0) - (durations.min() ?? 0)) * 1000
            e.check(
                "Track durations spread", "\(f1(spread)) ms", number: spread,
                c.tracks.count >= 2 && spread <= camerasMaxSpreadMs)
            e.check(
                "Thermal state", thermalName(c.thermalState), number: Double(c.thermalState),
                c.thermalState < ProcessInfo.ThermalState.serious.rawValue)
            e.info("Recorded", "\(f1(c.seconds)) s", number: c.seconds)
            return e
        }
    }

    /// Audio-clock maths (M0.9): how far the playhead strays from the wall clock.
    nonisolated enum LabClockMath {
        /// `samples` are (wall ns, playhead ns) pairs. Each reading's error is how far the playhead
        /// moved minus how far the wall clock moved since the first reading. Readings are grouped
        /// into one-second windows of wall time; the drift is the largest distance between a
        /// window's median error and the first window's, so event-delivery jitter does not count
        /// as drift. The jitter is the 95th percentile of each reading's distance from its window's
        /// median.
        static func drift(_ samples: [(wall: Int64, tl: Int64)]) -> (maxDriftMs: Double, jitterP95Ms: Double)
        {
            guard let first = samples.first, samples.count >= 2 else { return (0, 0) }
            var windows: [Int64: [Double]] = [:]
            for s in samples {
                let err = Double((s.tl - first.tl) - (s.wall - first.wall)) / 1e6
                windows[(s.wall - first.wall) / 1_000_000_000, default: []].append(err)
            }
            let keys = windows.keys.sorted()
            let medians = keys.map { median(windows[$0]!) }
            guard let base = medians.first else { return (0, 0) }
            let drift = medians.map { abs($0 - base) }.max() ?? 0
            var deviations: [Double] = []
            for (k, m) in zip(keys, medians) {
                deviations.append(contentsOf: windows[k]!.map { abs($0 - m) })
            }
            return (drift, percentile(deviations, 0.95))
        }

        static func median(_ v: [Double]) -> Double {
            percentile(v, 0.5)
        }

        static func percentile(_ v: [Double], _ p: Double) -> Double {
            guard !v.isEmpty else { return 0 }
            let s = v.sorted()
            let i = min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))
            return s[i]
        }
    }
#endif
