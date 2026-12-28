import AppKit
import CoreGraphics
import CoreImage

struct VideoFrame {
    let plan: VideoPlan
    let canvas: CGRect
    let caption: CIImage?

    init(plan: VideoPlan, size: CGSize) {
        self.plan = plan
        canvas = CGRect(origin: .zero, size: plan.aspect.canvas(size))
        let label = NSAttributedString(string: plan.caption, attributes: [
            .font: NSFont.systemFont(ofSize: max(12, canvas.height * 0.045), weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        caption = plan.caption.isEmpty ? nil : CIFilter(
            name: "CIAttributedTextImageGenerator",
            parameters: ["inputText": label, "inputScaleFactor": 1]
        )?.outputImage
    }

    func render(_ frame: CIImage, at output: Double) -> CIImage {
        let time = plan.sourceTime(output)
        let source = frame.extent.insetBy(dx: frame.extent.width * plan.cropX, dy: frame.extent.height * plan.cropY)
        let area = canvas.insetBy(dx: canvas.width * plan.padding, dy: canvas.height * plan.padding)
        let fit = min(area.width / source.width, area.height / source.height)
        let width = source.width * fit
        let height = source.height * fit
        let box = CGRect(x: canvas.midX - width / 2, y: canvas.midY - height / 2, width: width, height: height)
        let zoom = plan.magnification(at: time)
        let x = box.minX - width * (zoom - 1) * plan.focusX
        let y = box.minY - height * (zoom - 1) * (1 - plan.focusY)
        let transform = CGAffineTransform(translationX: x, y: y)
            .scaledBy(x: fit * zoom, y: fit * zoom)
            .translatedBy(x: -source.minX, y: -source.minY)
        let fill = plan.dark ? CIColor(red: 0.08, green: 0.09, blue: 0.12) : CIColor(red: 0.91, green: 0.93, blue: 0.96)
        var backdrop = CIImage(color: fill).cropped(to: canvas)
        var image = frame.transformed(by: transform).cropped(to: box)
        if plan.radius > 0 || plan.padding > 0 {
            let unit = min(width, height)
            if let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: box), "inputRadius": unit * plan.radius, "inputColor": CIColor.white
            ])?.outputImage {
                let clear = CIImage(color: .clear).cropped(to: canvas)
                image = image.applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputMaskImageKey: mask, kCIInputBackgroundImageKey: clear
                ])
                if plan.padding > 0 {
                    let shadow = mask.applyingFilter("CIColorMatrix", parameters: [
                        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.32)
                    ]).applyingGaussianBlur(sigma: unit * 0.018)
                        .transformed(by: CGAffineTransform(translationX: 0, y: -unit * 0.012))
                    backdrop = shadow.composited(over: backdrop)
                }
            }
        }
        var result = image.composited(over: backdrop)
        if let caption, time >= plan.effectStart, time < plan.effectEnd, caption.extent.width > 0 {
            let scale = min(1, canvas.width * 0.85 / caption.extent.width)
            let text = caption.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let positioned = text.transformed(by: CGAffineTransform(
                translationX: canvas.midX - text.extent.midX, y: canvas.height * 0.08 - text.extent.minY
            ))
            let plate = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.72))
                .cropped(to: positioned.extent.insetBy(dx: -12, dy: -6))
            result = positioned.composited(over: plate.composited(over: result))
        }
        return result.cropped(to: canvas)
    }
}
