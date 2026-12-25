#if DEBUG
    import AVFoundation
    import Foundation
    import UIKit

    #if canImport(ScreenCaptureKit)
        import ScreenCaptureKit
    #endif

    // The trial of iOS 27's own way to record the screen (ADR-103). ReplayKit's broadcast extension,
    // which the app records with, is marked "No longer supported" in the iOS 27 SDK.

    nonisolated extension LabCriteria {
        static let screenMaxSoundGapMs = 500.0
        static let screenMaxClockErrorMs = 100.0
        static let screenMinAwaySeconds = 10.0

        struct ScreenCapture: Equatable, Sendable {
            var backgroundMode: Bool
            var seconds: Double
            var frames: Int
            /// How long the app was behind other apps, and what still arrived.
            var awaySeconds: Double
            var framesAway: Int
            var sizes: [String]
            var orientations: [Int]
            var appSoundSeconds: Double
            /// Nil when the microphone was left off in Apple's picker.
            var microphoneSeconds: Double?
            /// The longest time without a sound buffer of either kind.
            var largestSoundGapMs: Double
            /// How far the newest picture's time is from the host clock when it arrives, median.
            var clockErrorMs: Double
            var peakMemoryMB: Double?
            var stopped: String?
        }

        static func screenCapture(_ s: ScreenCapture) -> LabEvaluation {
            var e = LabEvaluation()
            e.check(
                "Background mode “screen-capture”", s.backgroundMode ? "declared" : "missing",
                s.backgroundMode)
            e.check("Pictures", "\(s.frames)", number: Double(s.frames), s.frames > 0)
            e.check(
                "Time in other apps", "\(f1(s.awaySeconds)) s", number: s.awaySeconds,
                s.awaySeconds >= screenMinAwaySeconds)
            e.check(
                "Pictures of other apps", "\(s.framesAway)", number: Double(s.framesAway), s.framesAway > 0)
            e.check(
                "Longest gap in the sound", "\(f1(s.largestSoundGapMs)) ms", number: s.largestSoundGapMs,
                s.largestSoundGapMs <= screenMaxSoundGapMs)
            e.check(
                "Picture time against the host clock", "\(f1(s.clockErrorMs)) ms", number: s.clockErrorMs,
                abs(s.clockErrorMs) <= screenMaxClockErrorMs)
            if let mic = s.microphoneSeconds {
                e.check(
                    "Microphone", "\(f1(mic)) of \(f1(s.seconds)) s", number: mic, mic >= s.seconds * 0.95)
            } else {
                e.info("Microphone", "off in the picker")
            }
            e.info(
                "App sound", "\(f1(s.appSoundSeconds)) of \(f1(s.seconds)) s", number: s.appSoundSeconds)
            e.info("Sizes", s.sizes.joined(separator: ", "))
            e.info("Orientations", s.orientations.map(String.init).joined(separator: ", "))
            if let peak = s.peakMemoryMB { e.info("Peak memory", "\(f1(peak)) MB", number: peak) }
            if let stopped = s.stopped { e.check("Ran to the end", stopped, false) }
            return e
        }
    }

    nonisolated extension LabRunners {
        static var declaresScreenCapture: Bool {
            (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? [])
                .contains("screen-capture")
        }

        static func screenCapture(_ ctx: LabContext) async throws -> LabEvaluation {
            #if canImport(ScreenCaptureKit) && !targetEnvironment(simulator)
                guard #available(iOS 27.0, *) else { return .needsDevice("Needs iOS 27 or later.") }
                return try await ScreenCaptureTrial().run(ctx)
            #else
                return .needsDevice("Needs a device with iOS 27: the simulator can't record the screen.")
            #endif
        }
    }

    #if canImport(ScreenCaptureKit) && !targetEnvironment(simulator)
        @available(iOS 27.0, *)
        nonisolated final class ScreenCaptureTrial: NSObject, @unchecked Sendable, SCStreamOutput,
            SCStreamDelegate, SCContentSharingPickerObserver
        {
            private struct Seen {
                var frames = 0
                var framesAway = 0
                var sizes: [String] = []
                var orientations: [Int] = []
                var appSound = 0.0
                var microphone = 0.0
                var lastSoundNs: Int64?
                var largestGapNs: Int64 = 0
                var clockErrors: [Double] = []
                var away = false
                var stopped: String?
            }

            private struct Picked: @unchecked Sendable { let filter: SCContentFilter }

            private let lock = NSLock()
            private var seen = Seen()
            private var picked: CheckedContinuation<Picked, any Error>?
            private let queue = DispatchQueue(label: "lab.screen-capture")

            func run(_ ctx: LabContext) async throws -> LabEvaluation {
                let picker = SCContentSharingPicker.shared
                guard picker.isAvailable else {
                    return .failed("Screen recording is not allowed on this device.")
                }
                ctx.status("Choose the whole screen in Apple's picker, with the microphone on")
                var config = SCContentSharingPickerConfiguration()
                config.showsMicrophoneControl = true
                picker.defaultConfiguration = config
                picker.add(self)
                picker.isActive = true
                defer {
                    picker.isActive = false
                    picker.remove(self)
                }
                let filter = try await withCheckedThrowingContinuation { c in
                    lock.withLock { picked = c }
                    picker.present()
                }.filter

                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker])
                try audio.setActive(true)
                defer { try? audio.setActive(false, options: .notifyOthersOnDeactivation) }

                let settings = SCStreamConfiguration()
                settings.capturesAudio = true
                let stream = SCStream(filter: filter, configuration: settings, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
                if filter.isMicrophoneEnabled {
                    try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue)
                }
                let memory = LabMemorySampler()
                memory.start()
                watchTheApp()
                defer { NotificationCenter.default.removeObserver(self) }
                try await stream.startCapture()
                let start = HostTime.nowNs()
                var awayNs: Int64 = 0
                var last = start
                let wanted = ctx.quick ? 20 : 120
                while HostTime.nowNs() - start < Int64(wanted) * 1_000_000_000 {
                    try? await Task.sleep(for: .milliseconds(500))
                    let now = HostTime.nowNs()
                    let (away, stopped) = lock.withLock { (seen.away, seen.stopped) }
                    if away { awayNs += now - last }
                    last = now
                    if stopped != nil { break }
                    ctx.status(
                        "Recording: \((now - start) / 1_000_000_000) of \(wanted) s. Open other apps, turn the device, play a video"
                    )
                }
                let seconds = Double(HostTime.nowNs() - start) / 1e9
                try? await stream.stopCapture()
                let peak = memory.stop()?.peak
                let s = lock.withLock { seen }
                return LabCriteria.screenCapture(
                    .init(
                        backgroundMode: LabRunners.declaresScreenCapture, seconds: seconds, frames: s.frames,
                        awaySeconds: Double(awayNs) / 1e9, framesAway: s.framesAway, sizes: s.sizes,
                        orientations: s.orientations, appSoundSeconds: s.appSound,
                        microphoneSeconds: filter.isMicrophoneEnabled ? s.microphone : nil,
                        largestSoundGapMs: Double(s.largestGapNs) / 1e6,
                        clockErrorMs: LabClockMath.median(s.clockErrors), peakMemoryMB: peak,
                        stopped: s.stopped))
            }

            private func watchTheApp() {
                let center = NotificationCenter.default
                center.addObserver(
                    self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification,
                    object: nil)
                center.addObserver(
                    self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification,
                    object: nil)
            }

            @objc private func left() { lock.withLock { seen.away = true } }
            @objc private func cameBack() { lock.withLock { seen.away = false } }

            // MARK: The picker

            private func answer(_ result: Result<Picked, any Error>) {
                let c = lock.withLock {
                    defer { picked = nil }
                    return picked
                }
                c?.resume(with: result)
            }

            func contentSharingPicker(
                _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
            ) {
                answer(.success(Picked(filter: filter)))
            }

            func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
                answer(.failure(LabError("The picker was closed.")))
            }

            func contentSharingPickerStartDidFailWithError(_ error: any Error) {
                answer(.failure(error))
            }

            // MARK: The stream

            func stream(_ stream: SCStream, didStopWithError error: any Error) {
                lock.withLock { seen.stopped = error.localizedDescription }
            }

            func stream(
                _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType
            ) {
                let now = HostTime.nowNs()
                guard sample.isValid else { return }
                switch type {
                case .screen: picture(sample, now)
                case .audio: sound(sample, now, microphone: false)
                case .microphone: sound(sample, now, microphone: true)
                @unknown default: break
                }
            }

            private func picture(_ sample: CMSampleBuffer, _ now: Int64) {
                guard let image = sample.imageBuffer else { return }
                let info =
                    (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]])?.first
                let turned = info?[.videoOrientation] as? Int
                let size = "\(CVPixelBufferGetWidth(image))×\(CVPixelBufferGetHeight(image))"
                let error = Double(now) / 1e6 - sample.presentationTimeStamp.seconds * 1000
                lock.withLock {
                    seen.frames += 1
                    if seen.away { seen.framesAway += 1 }
                    if !seen.sizes.contains(size) { seen.sizes.append(size) }
                    if let turned, !seen.orientations.contains(turned) { seen.orientations.append(turned) }
                    if seen.clockErrors.count < 10_000 { seen.clockErrors.append(error) }
                }
            }

            private func sound(_ sample: CMSampleBuffer, _ now: Int64, microphone: Bool) {
                let seconds = sample.duration.seconds
                guard seconds.isFinite else { return }
                lock.withLock {
                    if microphone { seen.microphone += seconds } else { seen.appSound += seconds }
                    if let last = seen.lastSoundNs { seen.largestGapNs = max(seen.largestGapNs, now - last) }
                    seen.lastSoundNs = now
                }
            }
        }
    #endif
#endif
