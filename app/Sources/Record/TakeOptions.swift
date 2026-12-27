import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// The speeds a clip can be recorded at (iOS ADR-113).
nonisolated struct TakeSpeed: Hashable, Sendable {
    let speed: Speed
    let title: String

    static let normal = TakeSpeed(speed: .one, title: "1×")
    static let all = [
        TakeSpeed(speed: Speed(num: 3, den: 10), title: "0.3×"),
        TakeSpeed(speed: Speed(num: 1, den: 2), title: "0.5×"),
        normal,
        TakeSpeed(speed: Speed(num: 2, den: 1), title: "2×"),
        TakeSpeed(speed: Speed(num: 3, den: 1), title: "3×"),
    ]

    /// What the camera has to capture so that a slow clip still shows `fps` frames a second.
    func frameRate(for fps: Int) -> Int {
        speed.rate < 1 ? Int((Double(fps) / speed.rate).rounded(.up)) : fps
    }

    var name: String {
        speed.rate < 1 ? "Slow, \(title)" : speed.rate > 1 ? "Fast, \(title)" : "Normal"
    }
}

/// How long a take may get before it stops by itself.
nonisolated enum TakeLimit: Int, CaseIterable, Sendable {
    case none = 0
    case quarterMinute = 15
    case minute = 60
    case threeMinutes = 180

    var ns: Int64? { self == .none ? nil : Int64(rawValue) * 1_000_000_000 }

    var title: String {
        switch self {
        case .none: "No Limit"
        case .quarterMinute: "15 Seconds"
        case .minute: "60 Seconds"
        case .threeMinutes: "3 Minutes"
        }
    }

    var short: String {
        switch self {
        case .none: "∞"
        case .quarterMinute: "15s"
        case .minute: "60s"
        case .threeMinutes: "3m"
        }
    }

    var reached: String {
        "That’s \(title.lowercased()). Stop to open it in the editor, or delete the last clip to record it again."
    }
}

/// The last frame of a clip as a faint picture with bright outlines, to stand in the same place
/// for the next one.
nonisolated enum LineUpPicture {
    static let width: CGFloat = 540

    static func make(from frame: CVPixelBuffer) -> Data? {
        let whole = CIImage(cvPixelBuffer: frame)
        guard whole.extent.width > 0 else { return nil }
        let scale = min(1, width / whole.extent.width)
        let picture = whole.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let area = picture.extent

        let grey = CIFilter.colorControls()
        grey.inputImage = picture.clampedToExtent()
        grey.saturation = 0
        let edges = CIFilter.edges()
        edges.inputImage = grey.outputImage
        edges.intensity = 6
        let outline = CIFilter.maskToAlpha()
        outline.inputImage = edges.outputImage?.cropped(to: area)

        let faint = CIFilter.colorMatrix()
        faint.inputImage = picture
        faint.aVector = CIVector(x: 0, y: 0, z: 0, w: 0.35)

        guard let lines = outline.outputImage, let under = faint.outputImage,
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CIContext().pngRepresentation(
            of: lines.composited(over: under).cropped(to: area), format: .RGBA8, colorSpace: space)
    }
}
