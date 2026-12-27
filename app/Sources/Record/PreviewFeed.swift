import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Peak level of an LPCM buffer, for the microphone meter.
nonisolated enum AudioLevel {
    /// The meter's floor: quieter than this shows as empty.
    static let floorDb = -60.0

    /// The largest absolute sample (0…1) of a float32 or int16 LPCM buffer; 0 for other formats.
    static func peak(of sampleBuffer: CMSampleBuffer) -> Float {
        guard let asbd = SampleBuffers.asbd(of: sampleBuffer), asbd.mFormatID == kAudioFormatLinearPCM,
            let block = CMSampleBufferGetDataBuffer(sampleBuffer)
        else { return 0 }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard
            CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: &length, totalLengthOut: nil,
                dataPointerOut: &pointer) == kCMBlockBufferNoErr, let pointer, length > 0
        else { return 0 }
        let raw = UnsafeRawBufferPointer(start: pointer, count: length)
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        if isFloat, asbd.mBitsPerChannel == 32 {
            return peak(floats: raw.bindMemory(to: Float.self))
        }
        if !isFloat, asbd.mBitsPerChannel == 16 {
            return peak(int16s: raw.bindMemory(to: Int16.self))
        }
        return 0
    }

    static func peak(floats: UnsafeBufferPointer<Float>) -> Float {
        var m: Float = 0
        for v in floats { m = max(m, abs(v)) }
        return min(m, 1)
    }

    static func peak(int16s: UnsafeBufferPointer<Int16>) -> Float {
        var m: Int32 = 0
        for v in int16s { m = max(m, abs(Int32(v))) }
        return min(Float(m) / 32_768, 1)
    }

    /// Maps a linear peak to the meter's 0…1 scale: −60 dBFS and below is 0, 0 dBFS is 1.
    static func meter(peak: Float) -> Double {
        guard peak > 0 else { return 0 }
        let db = 20 * log10(Double(peak))
        return min(max((db - floorDb) / -floorDb, 0), 1)
    }
}

/// Shows synthetic frames in an `AVSampleBufferDisplayLayer`. Frames arrive on the capture
/// queue; at most one waits for the main thread, the rest are skipped (it is only a preview).
nonisolated final class FrameDisplay: @unchecked Sendable {
    private let layer: AVSampleBufferDisplayLayer
    private let lock = NSLock()
    private var pending = false

    /// Create on the main thread.
    init(layer: AVSampleBufferDisplayLayer) {
        self.layer = layer
    }

    func show(_ pixelBuffer: CVPixelBuffer) {
        let start = lock.withLock { () -> Bool in
            if pending { return false }
            pending = true
            return true
        }
        guard start, let own = SampleBuffers.copy(pixelBuffer), let sample = Self.sampleBuffer(own) else {
            if start { lock.withLock { pending = false } }
            return
        }
        let box = SampleBox(sample: sample)
        DispatchQueue.main.async {
            let renderer = self.layer.sampleBufferRenderer
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
            renderer.enqueue(box.sample)
            self.lock.withLock { self.pending = false }
        }
    }

    private static func sampleBuffer(_ pb: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &format) == noErr,
            let format
        else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        guard
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescription: format,
                sampleTiming: &timing, sampleBufferOut: &out) == noErr,
            let out
        else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(out, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return out
    }
}

private nonisolated struct SampleBox: @unchecked Sendable {
    let sample: CMSampleBuffer
}

/// The Record screen's view of the capture: it receives every sample (as the source's sink
/// before a take, as the recorder's tap during one), shows synthetic frames in the preview and
/// keeps the microphone level. Thread-safe; callbacks arrive on the capture queue.
nonisolated final class PreviewFeed: CaptureSink, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.simplecapture.record.preview", qos: .userInitiated)
    private let lock = NSLock()
    private var displays: [String: FrameDisplay] = [:]
    private var levelValue: Double = 0
    private var levelAtNs: Int64 = 0

    /// How fast the meter falls, per second, after a peak.
    static let fallPerSecond = 1.5

    func setDisplay(_ display: FrameDisplay, trackID: String) {
        lock.withLock { displays[trackID] = display }
    }

    /// Removes `display` if it is still the one shown for `trackID` (a newer view may have
    /// replaced it already).
    func removeDisplay(_ display: FrameDisplay, trackID: String) {
        lock.withLock {
            if displays[trackID] === display { displays[trackID] = nil }
        }
    }

    /// The microphone level (0…1) now, falling smoothly after the last peak.
    var level: Double {
        lock.withLock { Self.fallen(levelValue, sinceNs: HostTime.nowNs() - levelAtNs) }
    }

    func resetLevel() {
        lock.withLock { levelValue = 0 }
    }

    static func fallen(_ value: Double, sinceNs ns: Int64) -> Double {
        max(0, value - fallPerSecond * Double(max(ns, 0)) / 1e9)
    }

    func captureVideo(_ pixelBuffer: CVPixelBuffer, trackID: String, hostNs: Int64) {
        let d = lock.withLock { displays[trackID] }
        d?.show(pixelBuffer)
    }

    func captureAudio(_ sampleBuffer: CMSampleBuffer, trackID: String, hostNs: Int64) {
        let m = AudioLevel.meter(peak: AudioLevel.peak(of: sampleBuffer))
        let now = HostTime.nowNs()
        lock.withLock {
            let current = Self.fallen(levelValue, sinceNs: now - levelAtNs)
            if m >= current {
                levelValue = m
                levelAtNs = now
            }
        }
    }

    func captureDropped(trackID: String, count: Int) {}

    /// Before a take nothing records, so an interrupted preview simply resumes when the system
    /// gives the camera back.
    func captureInterrupted(_ interruption: CaptureInterruption) {}

    var keepsEveryFrame: Bool { false }
}
