import CoreGraphics
import Foundation

/// The picture of a screen recording, from the stored frames to the project's track (ADR-058):
/// turned upright by ReplayKit's orientation, cropped to the selection, scaled down to the
/// import limit, even sizes for 4:2:0.
nonisolated enum BroadcastGeometry {
    struct Plan: Equatable, Sendable {
        var width: Int
        var height: Int
        /// Maps the stored picture onto the output (`AVVideoCompositionLayerInstruction`).
        var transform: CGAffineTransform
        /// The upright screen, landscape or portrait, before the crop.
        var uprightLandscape: Bool
        /// The selection actually applied, normalized to the upright screen; nil for the whole
        /// screen.
        var region: CGRect?
    }

    /// The transform that draws a picture stored with `CGImagePropertyOrientation` `raw`
    /// upright (UIKit coordinates, y down; positive angles turn clockwise on screen).
    static func orientationTransform(_ raw: UInt32?) -> CGAffineTransform {
        switch raw ?? 1 {
        case 3, 4: CGAffineTransform(rotationAngle: .pi)  // down
        case 6, 7: CGAffineTransform(rotationAngle: .pi / 2)  // right: rotate clockwise
        case 8, 5: CGAffineTransform(rotationAngle: -.pi / 2)  // left: rotate counter-clockwise
        default: .identity
        }
    }

    /// A selection is used when it is a real rectangle inside the screen of at least 2 % per
    /// side; anything else records the whole screen.
    static func usableRegion(_ r: CGRect?) -> CGRect? {
        guard let r, r.width.isFinite, r.height.isFinite else { return nil }
        let c = r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !c.isNull, c.width >= 0.02, c.height >= 0.02 else { return nil }
        if c.width > 0.999, c.height > 0.999 { return nil }
        return c
    }

    static func plan(
        natural: CGSize, orientation: UInt32?, region: CGRect?, maxLongSide: Int = ImportClipInfo.maxLongSide
    )
        -> Plan
    {
        let rotate = orientationTransform(orientation)
        let box = CGRect(origin: .zero, size: natural).applying(rotate)
        var t = rotate.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        let upW = abs(box.width)
        let upH = abs(box.height)
        var w = upW
        var h = upH
        let used = usableRegion(region)
        if let r = used {
            t = t.concatenating(CGAffineTransform(translationX: -r.minX * upW, y: -r.minY * upH))
            w = r.width * upW
            h = r.height * upH
        }
        let long = max(w, h)
        if long > CGFloat(maxLongSide) {
            let s = CGFloat(maxLongSide) / long
            t = t.concatenating(CGAffineTransform(scaleX: s, y: s))
            w *= s
            h *= s
        }
        func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }
        return Plan(width: even(w), height: even(h), transform: t, uprightLandscape: upW > upH, region: used)
    }

    /// The screen in points, turned to match the recording, and the selection in those points.
    static func screenFrame(portraitSizePt s: CGSize, landscape: Bool, region: CGRect?) -> (
        frame: RectPt, region: RectPt?
    ) {
        let longSide = max(s.width, s.height)
        let shortSide = min(s.width, s.height)
        let w = Double(landscape ? longSide : shortSide)
        let h = Double(landscape ? shortSide : longSide)
        let frame = RectPt(x: 0, y: 0, w: w, h: h)
        let r = region.map {
            RectPt(
                x: Double($0.minX) * w, y: Double($0.minY) * h, w: Double($0.width) * w,
                h: Double($0.height) * h)
        }
        return (frame, r)
    }
}
