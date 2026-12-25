import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import SimpleCapture

/// The Frame panel sends the desktop's ops (engine/ui/src/components/editor/Inspector.svelte
/// Frame tab, lib/backgrounds.ts), and a picked picture becomes an upright PNG or JPEG file.
@Suite struct FrameEditsTests {
    static func canvas() throws -> ProjectCanvas { try EditorEditsTests.doc().output.canvas }

    static let canvasJSON =
        #"{"aspect":"original","ratio":{"num":16,"den":9},"fit":"contain","background":{"kind":"solid","color":[0.07,0.07,0.08,1]}}"#

    @Test func aspectsInTheDesktopOrder() {
        #expect(
            FrameEdits.aspects.map(FrameEdits.label) == ["Original", "16:9", "4:3", "1:1", "4:5", "9:16"])
    }

    @Test func setAspectChangesOnlyTheAspect() throws {
        try EditorEditsTests.expectEdit(
            FrameEdits.setAspect(try Self.canvas(), .r9x16),
            #"{"op":"set_canvas","canvas":\#(Self.canvasJSON.replacingOccurrences(of: #""aspect":"original""#, with: #""aspect":"9:16""#))}"#
        )
    }

    @Test func setFitChangesOnlyTheFit() throws {
        try EditorEditsTests.expectEdit(
            FrameEdits.setFit(try Self.canvas(), .cover),
            #"{"op":"set_canvas","canvas":\#(Self.canvasJSON.replacingOccurrences(of: #""fit":"contain""#, with: #""fit":"cover""#))}"#
        )
        #expect(FrameEdits.fitCaption(.cover).contains("cropped"))
        #expect(FrameEdits.fitCaption(.contain).contains("background"))
    }

    @Test func gradientBackgroundIsTheDesktopLinearAt135Degrees() throws {
        let g = FrameEdits.gradients[0]
        try EditorEditsTests.expectEdit(
            FrameEdits.setBackground(try Self.canvas(), FrameEdits.linear(g.from, g.to)),
            #"{"op":"set_canvas","canvas":{"aspect":"original","ratio":{"num":16,"den":9},"fit":"contain","background":{"kind":"linear","stops":[{"at":0,"color":[\#(59.0 / 255),\#(38.0 / 255),\#(103.0 / 255),1]},{"at":1,"color":[\#(188.0 / 255),\#(120.0 / 255),\#(236.0 / 255),1]}],"angle_deg":135}}}"#
        )
    }

    @Test func solidBackground() throws {
        try EditorEditsTests.expectEdit(
            FrameEdits.setBackground(try Self.canvas(), FrameEdits.solid("#ffffff")),
            #"{"op":"set_canvas","canvas":{"aspect":"original","ratio":{"num":16,"den":9},"fit":"contain","background":{"kind":"solid","color":[1,1,1,1]}}}"#
        )
    }

    /// Desktop ADR-110.
    @Test func theScreenAboveTheCameraNeedsATallFrame() throws {
        var c = try Self.canvas()
        guard case .setCanvas(let wide) = FrameEdits.setScreenAbove(c, 0.5) else { return }
        #expect(!FrameEdits.isStacked(wide), "a wide frame keeps the bubble")
        c.aspect = .r9x16
        guard case .setCanvas(let tall) = FrameEdits.setScreenAbove(c, 0.5) else { return }
        #expect(FrameEdits.isStacked(tall))
        guard case .setCanvas(let off) = FrameEdits.setScreenAbove(tall, nil) else { return }
        #expect(off == c)
    }

    @Test func spaceCornersAndShadowAroundThePicture() throws {
        let c = try Self.canvas()
        guard case .setCanvas(let some) = FrameEdits.setFrame(c, \.padding_1080, 40) else { return }
        #expect(some.frame == FrameStyle(padding_1080: 40))
        guard case .setCanvas(let none) = FrameEdits.setFrame(some, \.padding_1080, 0) else { return }
        #expect(none == c, "all at zero is no frame at all")
    }

    @Test func hexConversionsMatchTheDesktop() {
        #expect(TextStyling.hexToRgba("#2563eb") == Rgba(37.0 / 255, 99.0 / 255, 235.0 / 255, 1))
        #expect(TextStyling.hexToRgba("nonsense") == Rgba(0, 0, 0, 1))
        #expect(TextStyling.rgbaToHex(Rgba(1, 0.5, 2, 1)) == "#ff80ff")
        for s in FrameEdits.solids { #expect(TextStyling.rgbaToHex(TextStyling.hexToRgba(s.hex)) == s.hex) }
        #expect(FrameEdits.solids.count == 9 && FrameEdits.gradients.count == 6)
    }

    @Test func selectedBackgroundAndSummary() {
        let white = FrameEdits.solid("#ffffff")
        #expect(FrameEdits.isSolid(white, "#ffffff"))
        #expect(!FrameEdits.isSolid(white, "#121214"))
        #expect(FrameEdits.summary(white) == "White")
        let ocean = FrameEdits.gradients[1]
        let bg = FrameEdits.linear(ocean.from, ocean.to)
        #expect(FrameEdits.isGradient(bg, from: ocean.from, to: ocean.to))
        #expect(!FrameEdits.isSolid(bg, "#ffffff"))
        #expect(FrameEdits.summary(bg) == "Ocean gradient")
        #expect(
            FrameEdits.summary(FrameEdits.linear("#000000", "#010101", angle: 90)) == "Linear gradient, 90°")
        #expect(
            FrameEdits.summary(.image(asset: "a", sha256: "b", fit: .cover, focus_norm: PointF(x: 0, y: 0)))
                == "Image")
    }

    // MARK: Sections

    @Test func sectionFramingDefaultFitFill() throws {
        let d = try EditorEditsTests.doc()
        let own = FrameEdits.ownFraming(d, segment: "s0")
        #expect(own?.fit == .cover)
        #expect(FrameEdits.sectionFit(own) == .cover)
        #expect(FrameEdits.sectionFit(nil) == .standard)
        #expect(FrameEdits.ownFraming(d, segment: nil) == nil)
        try EditorEditsTests.expectEdit(
            FrameEdits.setFraming(segment: "s0", .standard, own: own),
            #"{"op":"set_segment_framing","segment_id":"s0","framing":null}"#)
        try EditorEditsTests.expectEdit(
            FrameEdits.setFraming(segment: "s0", .contain, own: own),
            #"{"op":"set_segment_framing","segment_id":"s0","framing":{"fit":"contain","focus_norm":{"x":0.25,"y":0.75}}}"#
        )
        try EditorEditsTests.expectEdit(
            FrameEdits.setFraming(segment: "s1", .cover),
            #"{"op":"set_segment_framing","segment_id":"s1","framing":{"fit":"cover","focus_norm":{"x":0.5,"y":0.5}}}"#
        )
        try EditorEditsTests.expectEdit(
            FrameEdits.setFraming(segment: "s0", .cover, focus: PointF(x: 0.1, y: 0.75), own: own),
            #"{"op":"set_segment_framing","segment_id":"s0","framing":{"fit":"cover","focus_norm":{"x":0.1,"y":0.75}}}"#
        )
    }

    // MARK: The picked picture

    static func image(w: Int, h: Int, alpha: Bool, type: UTType, orientation: Int? = nil) throws -> Data {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info =
            alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let ctx = try #require(
            CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: info))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: alpha ? 0.5 : 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let img = try #require(ctx.makeImage())
        let out = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        let props: [CFString: Any] = orientation.map { [kCGImagePropertyOrientation: $0] } ?? [:]
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return out as Data
    }

    static func read(_ url: URL) throws -> (type: String, w: Int, h: Int) {
        let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        return (
            CGImageSourceGetType(src) as String? ?? "", props[kCGImagePropertyPixelWidth] as? Int ?? 0,
            props[kCGImagePropertyPixelHeight] as? Int ?? 0
        )
    }

    @Test func pictureBecomesAnUprightJpegOrPng() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        // A JPEG rotated a quarter turn by EXIF orientation 6: upright, the sides swapped.
        let rotated = try Self.image(w: 64, h: 32, alpha: false, type: .jpeg, orientation: 6)
        let jpg = try BackgroundImageFile.write(rotated, in: dir)
        let a = try Self.read(jpg)
        #expect(a.type == UTType.jpeg.identifier && jpg.pathExtension == "jpg")
        #expect(a.w == 32 && a.h == 64)
        // Another format (TIFF here; HEIC from Photos goes the same way): JPEG.
        let tiff = try BackgroundImageFile.write(
            try Self.image(w: 30, h: 20, alpha: false, type: .tiff), in: dir)
        #expect(try Self.read(tiff).type == UTType.jpeg.identifier)
        // Transparency: PNG.
        let png = try BackgroundImageFile.write(
            try Self.image(w: 20, h: 10, alpha: true, type: .png), in: dir)
        #expect(try Self.read(png).type == UTType.png.identifier && png.pathExtension == "png")
        // Large: at most 4096 on the long side.
        let big = try BackgroundImageFile.write(
            try Self.image(w: 5000, h: 100, alpha: false, type: .jpeg), in: dir)
        let b = try Self.read(big)
        #expect(b.w == 4096 && b.h <= 100)
        #expect(throws: BackgroundImageFile.Failure.notAnImage) {
            try BackgroundImageFile.write(Data("not a picture".utf8), in: dir)
        }
    }
}
