import AppKit
import CoreGraphics
import CoreImage

struct VideoFrame {
    // Reuse compiled kernels across compositions without retaining transient video frames.
    static let context = CIContext(options: [.cacheIntermediates: false])

    private let plan: VideoPlan
    let canvas: CGRect
    private let layout: Layout
    private let caption: CIImage?

    init(plan: VideoPlan, size: CGSize, exporting: Bool = false) {
        self.plan = plan
        canvas = CGRect(origin: .zero, size: plan.aspect.canvas(size))
        layout = Layout(plan: plan, canvas: canvas, size: size, exporting: exporting)
        caption = Self.caption(plan.caption, canvas: canvas)
    }

    private static func caption(_ content: String, canvas: CGRect) -> CIImage? {
        guard !content.isEmpty else { return nil }
        let label = NSAttributedString(string: content, attributes: [
            .font: NSFont.systemFont(ofSize: max(12, canvas.height * 0.045), weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        guard let caption = CIFilter(
            name: "CIAttributedTextImageGenerator",
            parameters: ["inputText": label, "inputScaleFactor": 1]
        )?.outputImage, caption.extent.width > 0 else { return nil }
        let scale = min(1, canvas.width * 0.85 / caption.extent.width)
        let text = caption.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let positioned = text.transformed(by: CGAffineTransform(
            translationX: canvas.midX - text.extent.midX, y: canvas.height * 0.08 - text.extent.minY
        ))
        let plate = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.72))
            .cropped(to: positioned.extent.insetBy(dx: -12, dy: -6))
        return positioned.composited(over: plate)
    }

    private struct Layout {
        let size: CGSize
        let box: CGRect
        let fit: CGFloat
        let mask: CIImage?
        let backdrop: CIImage

        init(plan: VideoPlan, canvas: CGRect, size: CGSize, exporting: Bool) {
            self.size = size
            let source = CGRect(origin: .zero, size: size).insetBy(dx: size.width * plan.cropX, dy: size.height * plan.cropY)
            let area = canvas.insetBy(dx: canvas.width * plan.padding, dy: canvas.height * plan.padding)
            fit = min(area.width / source.width, area.height / source.height)
            let width = source.width * fit
            let height = source.height * fit
            box = CGRect(x: canvas.midX - width / 2, y: canvas.midY - height / 2, width: width, height: height)
            let fill = plan.dark ? CIColor(red: 0.08, green: 0.09, blue: 0.12) : CIColor(red: 0.91, green: 0.93, blue: 0.96)
            let background = CIImage(color: fill).cropped(to: canvas)
            let unit = min(width, height)
            guard plan.radius > 0 || plan.padding > 0,
                  let shape = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                      "inputExtent": CIVector(cgRect: box), "inputRadius": unit * plan.radius, "inputColor": CIColor.white
                  ])?.outputImage else {
                mask = nil
                backdrop = background
                return
            }
            mask = shape
            guard plan.padding > 0 else {
                backdrop = background
                return
            }
            let shadow = shape.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.32)
            ]).applyingGaussianBlur(sigma: unit * 0.018)
                .transformed(by: CGAffineTransform(translationX: 0, y: -unit * 0.012))
            let decorated = shadow.composited(over: background).cropped(to: canvas)
            // CIImage graphs are lazy. Materialize this constant blur once per export,
            // but avoid a full-size allocation on every thumbnail or slider change.
            if exporting, let bitmap = VideoFrame.context.createCGImage(decorated, from: canvas) {
                backdrop = CIImage(cgImage: bitmap)
            } else {
                backdrop = decorated
            }
        }
    }

    func render(_ frame: CIImage, at output: Double) -> CIImage {
        let time = plan.sourceTime(output)
        let source = frame.extent.insetBy(dx: frame.extent.width * plan.cropX, dy: frame.extent.height * plan.cropY)
        // A preview may supply a scaled image instead of the track's natural dimensions.
        let current = layout.size == frame.extent.size ? layout
            : Layout(plan: plan, canvas: canvas, size: frame.extent.size, exporting: false)
        let box = current.box
        let zoom = plan.magnification(at: time)
        let x = box.minX - box.width * (zoom - 1) * plan.focusX
        let y = box.minY - box.height * (zoom - 1) * (1 - plan.focusY)
        let transform = CGAffineTransform(translationX: x, y: y)
            .scaledBy(x: current.fit * zoom, y: current.fit * zoom)
            .translatedBy(x: -source.minX, y: -source.minY)
        var image = frame.transformed(by: transform).cropped(to: box)
        if let mask = current.mask {
            image = image.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: canvas)
            ])
        }
        var result = image.composited(over: current.backdrop)
        if let caption, time >= plan.effectStart, time < plan.effectEnd {
            result = caption.composited(over: result)
        }
        return result.cropped(to: canvas)
    }
}
