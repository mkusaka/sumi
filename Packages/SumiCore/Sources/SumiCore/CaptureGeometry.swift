import CoreGraphics
import Foundation

public enum CaptureGeometry {
    public static func region(from start: CGPoint, to end: CGPoint, within bounds: CGRect) -> CGRect {
        CGRect(
            x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y
        ).standardized.integral.intersection(bounds)
    }

    public static func displayOrigin(_ frame: CGRect, primary: CGRect) -> CGPoint {
        CGPoint(x: frame.minX, y: primary.maxY - frame.maxY)
    }

    // Keep stills at native resolution. H.264 requires even dimensions within the encoder limits.
    public static func outputSize(_ size: CGSize, pixels: CGFloat, video: Bool) -> CGSize {
        let scale = video ? min(pixels, 3840 / max(size.width, size.height), 2160 / min(size.width, size.height)) : pixels
        func dimension(_ value: CGFloat) -> Int {
            let count = Int((value * scale).rounded())
            return video ? max(2, count - count % 2) : max(1, count)
        }
        return CGSize(width: dimension(size.width), height: dimension(size.height))
    }
}
