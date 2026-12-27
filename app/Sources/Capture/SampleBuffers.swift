import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation

nonisolated enum CaptureError: LocalizedError, Equatable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): text
        }
    }
}

/// Small CoreMedia helpers shared by the writers and the synthetic source.
nonisolated enum SampleBuffers {
    static let pixelFormat420v = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    /// A packed float32 interleaved LPCM format description.
    static func floatFormat(sampleRate: Int, channels: Int) throws -> CMAudioFormatDescription {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0)
        var desc: CMAudioFormatDescription?
        let rc = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &desc)
        guard rc == noErr, let desc else {
            throw CaptureError.message("CMAudioFormatDescriptionCreate failed (\(rc))")
        }
        return desc
    }

    static func asbd(of sb: CMSampleBuffer) -> AudioStreamBasicDescription? {
        guard let desc = CMSampleBufferGetFormatDescription(sb) else { return nil }
        return CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee
    }

    /// An LPCM sample buffer of `frames` frames in `format`, its bytes filled by `fill` (zeroed
    /// first). Works for interleaved and non-interleaved layouts (the planes are contiguous).
    static func pcmBuffer(
        format: CMAudioFormatDescription, frames: Int, pts: CMTime,
        fill: (UnsafeMutableRawBufferPointer) -> Void = { _ in }
    ) throws -> CMSampleBuffer {
        guard frames > 0, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        else { throw CaptureError.message("an audio buffer needs frames and an LPCM format") }
        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let planes = nonInterleaved ? Int(max(asbd.mChannelsPerFrame, 1)) : 1
        let bytes = frames * Int(asbd.mBytesPerFrame) * planes
        var block: CMBlockBuffer?
        var rc = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard rc == noErr, let block else {
            throw CaptureError.message("CMBlockBufferCreateWithMemoryBlock failed (\(rc))")
        }
        var data: UnsafeMutablePointer<CChar>?
        rc = CMBlockBufferGetDataPointer(
            block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &data)
        guard rc == noErr, let data else {
            throw CaptureError.message("CMBlockBufferGetDataPointer failed (\(rc))")
        }
        let raw = UnsafeMutableRawBufferPointer(start: data, count: bytes)
        raw.initializeMemory(as: UInt8.self, repeating: 0)
        fill(raw)
        var sb: CMSampleBuffer?
        rc = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: frames, presentationTimeStamp: pts, packetDescriptions: nil,
            sampleBufferOut: &sb)
        guard rc == noErr, let sb else {
            throw CaptureError.message("CMAudioSampleBufferCreateReadyWithPacketDescriptions failed (\(rc))")
        }
        return sb
    }

    /// A copy of an LPCM buffer whose samples start at `startSample` in a `rate` timescale.
    static func retimed(_ sb: CMSampleBuffer, startSample: Int64, rate: Int32) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: rate),
            presentationTimeStamp: CMTime(value: startSample, timescale: rate),
            decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        let rc = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault, sampleBuffer: sb, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleBufferOut: &out)
        guard rc == noErr, let out else {
            throw CaptureError.message("CMSampleBufferCreateCopyWithNewTiming failed (\(rc))")
        }
        return out
    }

    /// The buffer without its first `skip` frames.
    static func dropping(_ sb: CMSampleBuffer, leadingFrames skip: Int) throws -> CMSampleBuffer {
        let n = CMSampleBufferGetNumSamples(sb)
        guard skip > 0 else { return sb }
        guard skip < n else { throw CaptureError.message("cannot skip \(skip) of \(n) frames") }
        var out: CMSampleBuffer?
        let rc = CMSampleBufferCopySampleBufferForRange(
            allocator: kCFAllocatorDefault, sampleBuffer: sb,
            sampleRange: CFRange(location: skip, length: n - skip), sampleBufferOut: &out)
        guard rc == noErr, let out else {
            throw CaptureError.message("CMSampleBufferCopySampleBufferForRange failed (\(rc))")
        }
        return out
    }

    /// A 420v pixel-buffer pool backed by IOSurfaces.
    static func pool420v(width: Int, height: Int) throws -> CVPixelBufferPool {
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat420v,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        let rc = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
        guard rc == kCVReturnSuccess, let pool else {
            throw CaptureError.message("CVPixelBufferPoolCreate failed (\(rc))")
        }
        return pool
    }

    /// The same 420v picture in a buffer of its own, for a preview layer: the layer changes a
    /// buffer's attachments on a thread of its own, and the encoder crashes when that happens to
    /// the buffer it is reading.
    static func copy(_ pb: CVPixelBuffer) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary
        guard
            CVPixelBufferCreate(
                kCFAllocatorDefault, CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), pixelFormat420v,
                attrs, &made) == kCVReturnSuccess,
            let made, CVPixelBufferGetPixelFormatType(pb) == pixelFormat420v,
            CVPixelBufferLockBaseAddress(pb, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard CVPixelBufferLockBaseAddress(made, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        for plane in 0..<2 {
            guard let from = CVPixelBufferGetBaseAddressOfPlane(pb, plane),
                let to = CVPixelBufferGetBaseAddressOfPlane(made, plane)
            else { return nil }
            let (a, b) = (
                CVPixelBufferGetBytesPerRowOfPlane(pb, plane), CVPixelBufferGetBytesPerRowOfPlane(made, plane)
            )
            for row in 0..<CVPixelBufferGetHeightOfPlane(pb, plane) {
                memcpy(to + row * b, from + row * a, min(a, b))
            }
        }
        CVBufferPropagateAttachments(pb, made)
        return made
    }

    static func tagBT709(_ pb: CVPixelBuffer) {
        CVBufferSetAttachment(
            pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(
            pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
            .shouldPropagate)
        CVBufferSetAttachment(
            pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
}
