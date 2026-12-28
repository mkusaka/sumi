import AppKit
import CoreImage
import CoreText
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum ImageTool: String, Codable, CaseIterable {
    case move = "Move"
    case resize = "Resize"
    case delete = "Delete"
    case arrow = "Arrow"
    case line = "Line"
    case box = "Rectangle"
    case circle = "Ellipse"
    case pen = "Pen"
    case label = "Text"
    case cover = "Redact"
    case mosaic = "Mosaic"
    case blur = "Blur"
    case crop = "Crop"
}

enum FrameFill: String, Codable, CaseIterable {
    case clear = "Transparent"
    case gray = "Mist"
    case white = "White"
    case dark = "Graphite"
    case sky = "Sky gradient"
}

enum Ink: String, Codable, CaseIterable {
    case red, blue, green, black, white

    var color: CGColor {
        switch self {
        case .red: return CGColor(red: 0.9, green: 0.16, blue: 0.19, alpha: 1)
        case .blue: return CGColor(red: 0.08, green: 0.39, blue: 0.9, alpha: 1)
        case .green: return CGColor(red: 0.05, green: 0.55, blue: 0.3, alpha: 1)
        case .black: return CGColor(gray: 0, alpha: 1)
        case .white: return CGColor(gray: 1, alpha: 1)
        }
    }
}

// Points are normalized to the original image, with the origin at its top left.
struct ImageMark: Codable {
    var tool: ImageTool
    var points: [CGPoint]
    var ink: Ink = .red
    var width: CGFloat = 4
    var text: String = ""

    var bounds: CGRect {
        points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.standardized
    }
}

struct ImageRecipe: Codable {
    var version = 1
    var padding: CGFloat = 0
    var radius: CGFloat = 0
    var shadow = false
    var fill: FrameFill = .clear
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var marks: [ImageMark] = []

    static let window = ImageRecipe(padding: 0.08, shadow: true, fill: .gray)

    static func load(_ url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let recipe = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard recipe.version == 1, (0 ... 0.5).contains(recipe.padding),
              (0 ... 200).contains(recipe.radius), !recipe.crop.isEmpty,
              CGRect(x: 0, y: 0, width: 1, height: 1).contains(recipe.crop) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return recipe
    }

    func save(_ url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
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

    static func export(source: URL, edits: URL, to destination: URL) throws {
        guard destination.standardizedFileURL != source.standardizedFileURL,
              destination.standardizedFileURL != edits.standardizedFileURL else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let jpeg = ["jpg", "jpeg"].contains(destination.pathExtension.lowercased())
        let image = try compose(original(source), recipe: ImageRecipe.load(edits), flatten: jpeg)
        let data = NSMutableData()
        let type: UTType = jpeg ? .jpeg : .png
        guard let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        try (data as Data).write(to: destination, options: .atomic)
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
        draw(image, in: full, on: context)
        // Never reveal pixels from under a redaction through a later filter.
        for mark in recipe.marks where mark.tool != .cover {
            try annotate(mark, source: image, context: context)
        }
        for mark in recipe.marks where mark.tool == .cover {
            try annotate(mark, source: image, context: context)
        }
        context.restoreGState()
        if recipe.shadow, pad > 0 { context.endTransparencyLayer() }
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

struct ImageEditor: View {
    let source: URL
    let edits: URL
    let onSave: () -> Void

    @State private var original: CGImage?
    @State private var preview: CGImage?
    @State private var recipe = ImageRecipe()
    @State private var past: [ImageRecipe] = []
    @State private var future: [ImageRecipe] = []
    @State private var tool = ImageTool.arrow
    @State private var ink = Ink.red
    @State private var width: CGFloat = 5
    @State private var caption = ""
    @State private var drag: [CGPoint] = []
    @State private var message: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("Tool", selection: $tool) {
                    ForEach(ImageTool.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                .accessibilityIdentifier("image.tool")
                Picker("Ink", selection: $ink) {
                    ForEach(Ink.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .fixedSize()
                Stepper("Size \(Int(width))", value: $width, in: 1 ... 32)
                Spacer()
                Button("Undo") { undo() }.disabled(past.isEmpty).keyboardShortcut("z")
                    .accessibilityIdentifier("image.undo")
                Button("Redo") { redo() }.disabled(future.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift])
                    .accessibilityIdentifier("image.redo")
                Button("Copy") { copy() }.disabled(preview == nil)
                    .accessibilityIdentifier("image.copy")
                Button("Export…") { export() }.disabled(preview == nil)
                    .accessibilityIdentifier("image.export")
            }
            if tool == .label {
                TextField("Enter text, then click the image", text: $caption)
            }
            if tool == .blur || tool == .mosaic || tool == .cover {
                Text("Use Redact to hide sensitive details. History retains the original image.")
                    .font(.callout)
            }
            GeometryReader { proxy in
                if let preview, let original {
                    let scale = min(proxy.size.width / CGFloat(preview.width),
                                    proxy.size.height / CGFloat(preview.height))
                    let size = CGSize(width: CGFloat(preview.width) * scale,
                                      height: CGFloat(preview.height) * scale)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: preview, scale: 1)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                        draft.stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        if tool == .pen {
                            drag.append(event.location)
                        } else {
                            drag = [event.startLocation, event.location]
                        }
                    }.onEnded { _ in
                        commitDrag(original, scale: scale)
                        drag.removeAll()
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Image canvas")
                    .accessibilityIdentifier("image.canvas")
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .background(.black.opacity(0.08))
            HStack {
                Picker("Background", selection: setting(\.fill)) {
                    ForEach(FrameFill.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Stepper("Padding \(Int((recipe.padding * 100).rounded()))%",
                        value: setting(\.padding), in: 0 ... 0.4, step: 0.01)
                Stepper("Radius \(Int(recipe.radius))", value: setting(\.radius), in: 0 ... 120)
                Toggle("Shadow", isOn: setting(\.shadow))
                    .accessibilityIdentifier("image.shadow")
                Button("Reset") { apply(ImageRecipe()) }
                    .accessibilityIdentifier("image.reset")
            }
            .disabled(preview == nil)
            if let preview {
                Text("\(String(preview.width)) × \(String(preview.height)) px")
                    .font(.caption.monospacedDigit())
                    .accessibilityIdentifier("image.dimensions")
            }
            if let message {
                Text(message).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .padding()
        .frame(minWidth: 780, minHeight: 420)
        .onAppear {
            do {
                let loaded = try ImageRecipe.load(edits)
                let image = try ImageRender.original(source)
                preview = try ImageRender.compose(image, recipe: loaded)
                recipe = loaded
                original = image
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private var draft: Path {
        Path { path in
            guard let first = drag.first, let last = drag.last else { return }
            let rect = CGRect(x: first.x, y: first.y, width: last.x - first.x, height: last.y - first.y)
            switch tool {
            case .circle: path.addEllipse(in: rect.standardized)
            case .pen, .line, .arrow, .move, .label: path.addLines(drag)
            default: path.addRect(rect.standardized)
            }
        }
    }

    private func setting<T>(_ key: WritableKeyPath<ImageRecipe, T>) -> Binding<T> {
        Binding(get: { recipe[keyPath: key] }, set: { value in
            var next = recipe
            next[keyPath: key] = value
            apply(next)
        })
    }

    private func commitDrag(_ image: CGImage, scale: CGFloat) {
        guard scale > 0 else { return }
        let (crop, pad) = ImageRender.geometry(image, recipe)
        let points = drag.map { point in
            CGPoint(x: min(crop.maxX, max(crop.minX, point.x / scale - pad + crop.minX)) / CGFloat(image.width),
                    y: min(crop.maxY, max(crop.minY, point.y / scale - pad + crop.minY)) / CGFloat(image.height))
        }
        guard let a = points.first, let b = points.last else { return }
        var next = recipe
        let mark = ImageMark(tool: tool, points: points, ink: ink, width: width, text: caption)
        switch tool {
        case .delete, .resize, .move:
            guard let index = next.marks.lastIndex(where: { $0.bounds.insetBy(dx: -0.02, dy: -0.02).contains(a) }) else { return }
            if tool == .delete {
                next.marks.remove(at: index)
                apply(next)
                return
            }
            let bounds = next.marks[index].bounds
            if tool == .resize {
                if next.marks[index].tool == .label {
                    next.marks[index].width = width
                } else {
                    let sx = bounds.width > 0 ? max(0.01, (b.x - bounds.minX) / bounds.width) : 1
                    let sy = bounds.height > 0 ? max(0.01, (b.y - bounds.minY) / bounds.height) : 1
                    next.marks[index].points = recipe.marks[index].points.map { point in
                        CGPoint(x: bounds.minX + (point.x - bounds.minX) * sx,
                                y: bounds.minY + (point.y - bounds.minY) * sy)
                    }
                }
                apply(next)
                return
            }
            let dx = max(-bounds.minX, min(1 - bounds.maxX, b.x - a.x))
            let dy = max(-bounds.minY, min(1 - bounds.maxY, b.y - a.y))
            next.marks[index].points = recipe.marks[index].points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        case .crop:
            guard !mark.bounds.isEmpty else { return }
            next.crop = mark.bounds
        case .label:
            guard !caption.isEmpty else { return }
            next.marks.append(mark)
        default:
            guard a != b || tool == .pen else { return }
            next.marks.append(mark)
        }
        apply(next)
    }

    private func persist(_ next: ImageRecipe) -> Bool {
        guard let original else { return false }
        do {
            let result = try ImageRender.compose(original, recipe: next)
            try next.save(edits)
            recipe = next
            preview = result
            message = nil
            onSave()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    private func apply(_ next: ImageRecipe) {
        let previous = recipe
        guard persist(next) else { return }
        if past.count >= 50 { past.removeFirst() }
        past.append(previous)
        future.removeAll()
    }

    private func undo() {
        let previous = recipe
        guard let target = past.last, persist(target) else { return }
        past.removeLast()
        future.append(previous)
    }

    private func redo() {
        let previous = recipe
        guard let target = future.last, persist(target) else { return }
        future.removeLast()
        past.append(previous)
    }

    private func copy() {
        guard let preview else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        clipboard.writeObjects([NSImage(cgImage: preview, size: .zero)])
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = "Sumi.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ImageRender.export(source: source, edits: edits, to: url)
        } catch {
            message = error.localizedDescription
        }
    }
}
