import CoreImage
import CoreVideo
import Foundation
import ImageIO
import Testing

@testable import SimpleCapture

/// Desktop ADR-088: the phone's camera picture for the Mac's preview bubble.
@Suite struct PreviewJPEGStoreTests {
    private func buffer(_ w: Int, _ h: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs, &pb)
        return try #require(pb)
    }

    @Test func aFrameBecomesASmallJPEGAtMostAFewTimesASecond() async throws {
        let now = Date()
        nonisolated(unsafe) var t = now
        let store = PreviewJPEGStore(clock: { t })
        let pb = try buffer(1280, 720)
        store.captureVideo(pb, trackID: "camera", hostNs: 0)
        store.captureVideo(pb, trackID: "camera", hostNs: 1)  // too soon: skipped
        let f = try #require(await store.frame(since: nil, wait: .seconds(60)))
        #expect(f.width == 320 && f.height == 180, "fits 320 px on the long side")
        #expect(f.jpeg.count <= PreviewJPEGStore.maxBytes)
        let src = try #require(CGImageSourceCreateWithData(f.jpeg as CFData, nil))
        #expect(CGImageSourceGetType(src) as String? == "public.jpeg")
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.current?.seq == f.seq, "the second frame came too soon to encode")

        t = now.addingTimeInterval(1)
        store.captureVideo(pb, trackID: "camera", hostNs: 2)
        let g = try #require(await store.frame(since: f.seq, wait: .seconds(60)))
        #expect(g.seq == f.seq + 1)
    }

    @Test func askingForANewerPictureWaitsThenAnswersWithTheNewest() async {
        let store = PreviewJPEGStore()
        #expect(await store.frame(since: nil, wait: .milliseconds(50)) == nil)
        store.put(jpeg: Data([1]), width: 2, height: 2)
        let same = await store.frame(since: 1, wait: .milliseconds(80))
        #expect(same?.seq == 1, "nothing newer: the newest there is")
        store.clear()
        #expect(store.current == nil)
    }
}
