import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct EditorImage {
    let pixels: CGImage
    fileprivate let source: URL
}

/// Keep full-resolution pixels paired with their source and validated edit revision.
struct ImagePreview {
    let pixels: CGImage
    fileprivate let source: URL
    fileprivate let recipe: ImageRecipe
}

enum ImageRender {
    private static let filters = CIContext()

    static func prepareWindow(edits: URL) throws {
        guard !FileManager.default.fileExists(atPath: edits.path) else { return }
        try ImageRecipe.window.save(edits)
    }

    static func original(_ source: URL) throws -> CGImage {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(input, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }

    static func render(source: URL, edits: URL) throws -> CGImage {
        try compose(original(source), recipe: ImageRecipe.load(edits))
    }

    static func export(source: URL, edits: URL, to destination: URL, preview: ImagePreview? = nil) throws {
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        guard target != source.resolvingSymlinksInPath().standardizedFileURL,
              target != edits.resolvingSymlinksInPath().standardizedFileURL else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let jpeg = ["jpg", "jpeg"].contains(destination.pathExtension.lowercased())
        let recipe = try ImageRecipe.load(edits)
        guard try EntryKind.read(source) == .file else { throw CocoaError(.fileReadNoPermission) }
        let image: CGImage
        if let preview {
            guard preview.source == source, preview.recipe == recipe else { throw CocoaError(.fileReadUnknown) }
            // JPEG needs a white base beneath transparent pixels, including rounded corners.
            if jpeg, recipe.fill == .clear {
                image = try compose(original(source), recipe: recipe, flatten: true)
            } else {
                image = preview.pixels
            }
        } else {
            image = try compose(original(source), recipe: recipe, flatten: jpeg)
        }
        try Task.checkCancellation()
        // Stream to a sibling file so large PNGs do not need a second encoded buffer in memory.
        let manager = FileManager.default
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".sumi-" + UUID().uuidString).appendingPathExtension(jpeg ? "jpg" : "png")
        defer { try? manager.removeItem(at: temporary) }
        let type: UTType = jpeg ? .jpeg : .png
        guard let writer = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        guard try ImageRecipe.load(edits) == recipe else { throw CocoaError(.fileReadUnknown) }
        switch try EntryKind.read(destination) {
        case .file: _ = try manager.replaceItemAt(destination, withItemAt: temporary)
        case .missing: try manager.moveItem(at: temporary, to: destination)
        default: throw CocoaError(.fileWriteNoPermission)
        }
    }

    static func geometry(_ image: CGImage, _ recipe: ImageRecipe) -> (crop: CGRect, pad: CGFloat) {
        let pixels = CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height))
        let crop = recipe.crop.applying(pixels).integral
        return (crop, (min(crop.width, crop.height) * recipe.padding).rounded())
    }

    private static func draw(_ image: CGImage, in rect: CGRect, on context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    static func compose(_ image: CGImage, recipe: ImageRecipe, flatten: Bool = false) throws -> CGImage {
        try recipe.validate()
        try Task.checkCancellation()
        let (crop, pad) = geometry(image, recipe)
        let frame = CGRect(x: pad, y: pad, width: crop.width, height: crop.height)
        let canvas = frame.insetBy(dx: -pad, dy: -pad)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.translateBy(x: 0, y: canvas.height)
        context.scaleBy(x: 1, y: -1)
        let paint: (CGFloat) -> Void = { value in
            context.setFillColor(gray: value, alpha: 1)
            context.fill(canvas)
        }
        switch recipe.fill {
        case .clear: if flatten { paint(1) }
        case .white: paint(1)
        case .gray: paint(0.93)
        case .dark: paint(0.15)
        case .sky:
            if let gradient = CGGradient(colorSpace: space,
                                         colorComponents: [0.89, 0.94, 1, 1, 0.61, 0.7, 0.87, 1],
                                         locations: nil, count: 2) {
                context.drawLinearGradient(gradient, start: .zero,
                                           end: CGPoint(x: canvas.width, y: canvas.height), options: [])
            }
        }
        if recipe.shadow, pad > 0 {
            context.setShadow(offset: CGSize(width: 0, height: -pad * 0.12), blur: pad * 0.45,
                              color: CGColor(gray: 0, alpha: 0.28))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        context.saveGState()
        let radius = min(recipe.radius, min(frame.width, frame.height) / 2)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.translateBy(x: pad - crop.minX, y: pad - crop.minY)
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        try Task.checkCancellation()
        let protected = try filterInput(image, marks: recipe.marks)
        draw(protected, in: full, on: context)
        // A filter must not spread covered pixels into neighboring visible areas.
        for mark in recipe.marks where mark.tool != .cover {
            try Task.checkCancellation()
            try annotate(mark, source: protected, context: context)
        }
        for mark in recipe.marks where mark.tool == .cover {
            try annotate(mark, source: image, context: context)
        }
        context.restoreGState()
        try Task.checkCancellation()
        if recipe.shadow, pad > 0 { context.endTransparencyLayer() }
        guard let output = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return output
    }

    private static func filterInput(_ image: CGImage, marks: [ImageMark]) throws -> CGImage {
        guard marks.contains(where: { $0.tool == .cover }),
              marks.contains(where: { $0.tool == .blur || $0.tool == .mosaic }) else { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.translateBy(x: 0, y: CGFloat(image.height))
        context.scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), on: context)
        for mark in marks where mark.tool == .cover {
            try annotate(mark, source: image, context: context)
        }
        guard let output = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return output
    }

    private static func annotate(_ mark: ImageMark, source: CGImage, context: CGContext) throws {
        let scale = CGAffineTransform(scaleX: CGFloat(source.width), y: CGFloat(source.height))
        let points = mark.points.map { $0.applying(scale) }
        guard let a = points.first, let b = points.last else { return }
        let rect = mark.bounds.applying(scale).integral
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(mark.ink.color)
        context.setFillColor(mark.ink.color)
        context.setLineWidth(mark.width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch mark.tool {
        case .pen, .line, .arrow:
            context.addLines(between: points)
            if mark.tool == .arrow {
                let angle = atan2(b.y - a.y, b.x - a.x)
                for delta: CGFloat in [-0.5, 0.5] {
                    context.move(to: b)
                    context.addLine(to: CGPoint(x: b.x - cos(angle + delta) * mark.width * 4,
                                                y: b.y - sin(angle + delta) * mark.width * 4))
                }
            }
            context.strokePath()
        case .box: context.stroke(rect)
        case .circle: context.strokeEllipse(in: rect)
        case .cover:
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(rect)
        case .label:
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, mark.width * 6, nil)
            let string = NSAttributedString(string: mark.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): mark.ink.color
            ])
            context.translateBy(x: a.x, y: a.y + CTFontGetAscent(font))
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        case .mosaic, .blur:
            guard !rect.isEmpty, let fragment = source.cropping(to: rect) else { return }
            let input = CIImage(cgImage: fragment)
            let result = mark.tool == .blur
                ? input.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 12])
                : input.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: 16])
            guard let output = filters.createCGImage(result, from: input.extent) else {
                throw CocoaError(.fileWriteUnknown)
            }
            draw(output, in: rect, on: context)
        case .move, .resize, .delete, .crop: break
        }
    }
}

/// Serialize full-resolution work per editor. Discard cancelled requests before allocating the canvas.
actor ImageWorker {
    func load(_ source: URL, edits: URL) throws -> (EditorImage, ImageRecipe) {
        try Task.checkCancellation()
        return try (EditorImage(pixels: ImageRender.original(source), source: source), ImageRecipe.load(edits))
    }

    func preview(_ image: EditorImage, recipe: ImageRecipe) throws -> ImagePreview {
        try Task.checkCancellation()
        let pixels = try ImageRender.compose(image.pixels, recipe: recipe)
        return ImagePreview(pixels: pixels, source: image.source, recipe: recipe)
    }

    func export(source: URL, edits: URL, to destination: URL, preview: ImagePreview) throws {
        try Task.checkCancellation()
        try ImageRender.export(source: source, edits: edits, to: destination, preview: preview)
    }
}
