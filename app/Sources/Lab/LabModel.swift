#if DEBUG
    import AVFoundation
    import EngineFFI
    import Foundation
    import Observation
    import UIKit

    /// Runs the Lab items one at a time, keeps their results and writes each run to
    /// Documents/Lab (docs/PLAN.md D.3 "Lab").
    @Observable
    final class LabModel {
        let app: AppModel
        let render = LabRenderController()
        private(set) var results: [LabItemID: LabResult] = [:]
        private(set) var running: LabItemID?
        private(set) var runningAll = false
        private(set) var status = ""
        private(set) var lastLog: URL?
        private(set) var logError: String?
        var quick = false
        private var launchHandled = false

        init(app: AppModel) {
            self.app = app
        }

        var isBusy: Bool { running != nil || runningAll }

        private func context() -> LabContext? {
            guard let client = app.client else { return nil }
            return LabContext(
                client: client, paths: app.paths, quick: quick,
                status: { [weak self] text in Task { @MainActor in self?.status = text } })
        }

        /// `-scLab <item>` (or `all`): runs once, in quick mode, when the screen first appears.
        func runFromLaunchArgument() async {
            guard !launchHandled, let arg = app.launch.labItem else { return }
            launchHandled = true
            quick = true
            if arg == "all" {
                await runAll()
            } else if let item = LabItemID(rawValue: arg) {
                await runAndLog([item])
            }
        }

        func run(_ item: LabItemID) async {
            guard !isBusy else { return }
            await runAndLog([item])
        }

        func runAll() async {
            guard !isBusy else { return }
            runningAll = true
            await runAndLog(LabItemID.unattended)
            runningAll = false
        }

        private func runAndLog(_ items: [LabItemID]) async {
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            var done: [LabResult] = []
            for item in items {
                done.append(await runOne(item, keepPattern: items.count == 1))
            }
            do {
                lastLog = try LabLog.write(done, quick: quick, to: app.paths.projects)
                logError = nil
            } catch {
                logError = "The results could not be saved: \(error.localizedDescription)"
            }
        }

        private func runOne(_ item: LabItemID, keepPattern: Bool) async -> LabResult {
            running = item
            results[item] = nil
            status = "Starting"
            let started = Date()
            let t0 = DispatchTime.now().uptimeNanoseconds
            let evaluation: LabEvaluation
            if let ctx = context() {
                do {
                    switch item {
                    case .text: evaluation = try await LabRunners.text(ctx)
                    case .render: evaluation = await runRender(keepPattern: keepPattern)
                    case .audioClock: evaluation = try await runAudioClock(ctx)
                    case .export: evaluation = try await LabRunners.export(ctx)
                    case .decode: evaluation = try await LabRunners.decode(ctx)
                    case .twoCameras: evaluation = try await LabRunners.twoCameras(ctx)
                    case .screenCapture: evaluation = try await LabRunners.screenCapture(ctx)
                    }
                } catch {
                    evaluation = .failed(error.localizedDescription)
                }
            } else {
                evaluation = .failed(app.startupError ?? "The engine did not start.")
            }
            let seconds = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
            let result = LabResult(
                item: item, evaluation: evaluation, quick: quick, startedAt: started, seconds: seconds)
            results[item] = result
            running = nil
            status = ""
            return result
        }

        // MARK: Render (M0.8)

        private func runRender(keepPattern: Bool) async -> LabEvaluation {
            render.show()
            defer { if !keepPattern { render.hide() } }
            status = "Waiting for the test pattern"
            for _ in 0..<100 where !render.attached {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard render.attached else {
                return .failed(render.error ?? "The test pattern did not appear.")
            }
            let cyclesBefore = render.cycles
            status = "Warming up"
            try? await Task.sleep(for: .seconds(1))
            var windows: [Double] = []
            var last = (render.currentFrames(), DispatchTime.now().uptimeNanoseconds)
            for s in 1...LabCriteria.renderSeconds {
                status = "Measuring: \(s) of \(LabCriteria.renderSeconds) s"
                try? await Task.sleep(for: .seconds(1))
                let now = (render.currentFrames(), DispatchTime.now().uptimeNanoseconds)
                let dt = Double(now.1 - last.1) / 1e9
                windows.append(dt > 0 ? Double(now.0 - last.0) / dt : 0)
                last = now
            }
            status = "Parking, as when the app leaves the screen"
            render.park()
            let parked = render.currentFrames()
            try? await Task.sleep(for: .seconds(1))
            let whileParked = render.currentFrames() - parked
            status = "Resuming"
            render.resume()
            let resumed = render.currentFrames()
            try? await Task.sleep(for: .seconds(1))
            let afterResume = render.currentFrames() - resumed
            return LabCriteria.render(
                .init(
                    windowFps: windows, framesWhileParked: whileParked, framesAfterResume: afterResume,
                    appCycles: render.cycles - cyclesBefore, error: render.error))
        }

        // MARK: Audio clock (M0.9)

        private final class Readings {
            var samples: [(wall: Int64, tl: Int64)] = []
        }

        private func runAudioClock(_ ctx: LabContext) async throws -> LabEvaluation {
            let seconds = ctx.quick ? 10 : 60
            let demo = try await LabRunners.makeDemo(
                ctx, seconds: seconds + 3, title: "Lab audio clock", sctrk: true)
            let session = AVAudioSession.sharedInstance()
            let readings = Readings()
            var subscription: EngineEventSubscription?
            do {
                _ = try await ctx.client.openEditor(dir: demo.dir)
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                await ctx.client.audioReset()
                subscription = app.hub.subscribe { event in
                    if case .editorPlayhead(let p) = event, p.playing {
                        readings.samples.append((Int64(DispatchTime.now().uptimeNanoseconds), p.tl_ns))
                    }
                }
                _ = try await ctx.client.editor("play", ["from_tl_ns": 0])
                for s in 1...seconds {
                    try? await Task.sleep(for: .seconds(1))
                    let d = LabClockMath.drift(readings.samples)
                    status = "Playing: \(s) of \(seconds) s, drift \(LabCriteria.f1(d.maxDriftMs)) ms"
                }
                _ = try? await ctx.client.editor("pause")
            } catch {
                subscription?.cancel()
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                await LabRunners.cleanup(ctx, demo)
                throw error
            }
            subscription?.cancel()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            await LabRunners.cleanup(ctx, demo)
            let s = readings.samples
            let span = s.count >= 2 ? Double(s[s.count - 1].wall - s[0].wall) / 1e9 : 0
            let d = LabClockMath.drift(s)
            return LabCriteria.audioClock(
                .init(seconds: span, samples: s.count, maxDriftMs: d.maxDriftMs, jitterP95Ms: d.jitterP95Ms))
        }
    }

    /// The Render item's engine object and the live numbers the screen shows (M0.8). The test
    /// pattern view calls `attach`/`resize`/`detach`; the screen forwards the app's resign-active
    /// and become-active notifications, so no GPU work runs in the background (D.6).
    @Observable
    final class LabRenderController {
        private(set) var visible = false
        private(set) var attached = false
        private(set) var frames: UInt64 = 0
        private(set) var liveFps = 0.0
        private(set) var cycles = 0
        private(set) var error: String?
        @ObservationIgnored private var renderer: LabRender?
        @ObservationIgnored private var poll: Task<Void, Never>?
        @ObservationIgnored private var inactive = false

        func show() {
            visible = true
            startPolling()
        }

        func hide() {
            visible = false
            detach()
            poll?.cancel()
            poll = nil
        }

        func currentFrames() -> UInt64 {
            renderer?.frames() ?? frames
        }

        func attach(layer: UInt64, width: UInt32, height: UInt32) {
            let r = renderer ?? LabRender()
            renderer = r
            do {
                try r.attach(layer: layer, widthPx: width, heightPx: height)
                attached = true
                error = nil
                if inactive { r.setActive(active: false) }
            } catch {
                attached = false
                self.error = error.localizedDescription
            }
        }

        func resize(width: UInt32, height: UInt32) {
            renderer?.resize(widthPx: width, heightPx: height)
        }

        func detach() {
            renderer?.detach()
            attached = false
        }

        func park() { renderer?.setActive(active: false) }

        func resume() {
            if !inactive { renderer?.setActive(active: true) }
        }

        /// Synchronous: returns once the render thread is parked.
        func appWillResignActive() {
            inactive = true
            renderer?.setActive(active: false)
        }

        func appDidBecomeActive() {
            guard inactive else { return }
            inactive = false
            renderer?.setActive(active: true)
            cycles += 1
        }

        private func startPolling() {
            guard poll == nil else { return }
            poll = Task { [weak self] in
                var last: (UInt64, UInt64)?
                while !Task.isCancelled {
                    guard let self else { return }
                    let now = (self.currentFrames(), DispatchTime.now().uptimeNanoseconds)
                    if let last, now.1 > last.1 {
                        self.liveFps = Double(now.0 &- last.0) / (Double(now.1 - last.1) / 1e9)
                    }
                    self.frames = now.0
                    if let e = self.renderer?.error() { self.error = e }
                    last = now
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    /// Writes Lab results to Documents/Lab as JSON, so the owner can share them from Files.
    nonisolated enum LabLog {
        struct File: Codable, Sendable {
            var appVersion: String
            var build: String
            var device: String
            var system: String
            var quick: Bool
            var writtenAt: Date
            var results: [LabResult]
        }

        static var deviceModel: String {
            if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
                return "\(sim) (Simulator)"
            }
            var u = utsname()
            uname(&u)
            return withUnsafeBytes(of: u.machine) { raw in
                String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
        }

        static func fileName(for results: [LabResult], at date: Date) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let what = results.count == 1 ? results[0].item.rawValue : "all"
            return "\(f.string(from: date)) \(what).json"
        }

        @discardableResult
        static func write(_ results: [LabResult], quick: Bool, to documents: URL, now: Date = Date()) throws
            -> URL
        {
            let dir = documents.appendingPathComponent("Lab", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = File(
                appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    ?? "",
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                device: deviceModel,
                system: "\(ProcessInfo.processInfo.operatingSystemVersionString)",
                quick: quick, writtenAt: now, results: results)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            enc.keyEncodingStrategy = .convertToSnakeCase
            enc.dateEncodingStrategy = .iso8601
            let url = dir.appendingPathComponent(fileName(for: results, at: now))
            try enc.encode(file).write(to: url, options: .atomic)
            return url
        }
    }
#endif
