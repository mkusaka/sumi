import CoreGraphics
import Foundation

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
struct ImageMark: Codable, Equatable {
    var tool: ImageTool
    var points: [CGPoint]
    var ink: Ink = .red
    var width: CGFloat = 4
    var text: String = ""

    var bounds: CGRect {
        points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.standardized
    }
}

struct ImageRecipe: Codable, Equatable {
    var version = 1
    var padding: CGFloat = 0
    var radius: CGFloat = 0
    var shadow = false
    var fill: FrameFill = .clear
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var marks: [ImageMark] = []

    static let window = ImageRecipe(padding: 0.08, shadow: true, fill: .gray)

    static func load(_ url: URL) throws -> Self {
        switch try EntryKind.read(url) {
        case .missing: return Self()
        case .file: break
        default: throw CocoaError(.fileReadNoPermission)
        }
        let recipe = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try recipe.validate()
        return recipe
    }

    func validate() throws {
        guard version == 1, (0 ... 0.5).contains(padding),
              (0 ... 200).contains(radius), !crop.isEmpty,
              CGRect(x: 0, y: 0, width: 1, height: 1).contains(crop),
              marks.allSatisfy({ mark in
                  !mark.points.isEmpty && (1 ... 32).contains(mark.width) &&
                      (mark.tool != .cover || !mark.bounds.isEmpty) &&
                      mark.points.allSatisfy { point in
                          (0 ... 1).contains(point.x) && (0 ... 1).contains(point.y)
                      }
              }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func save(_ url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// A frame preset never transfers source content, crop, or annotations between projects.
struct ImagePreset: Codable, Identifiable, Equatable {
    var id: String { name }
    let name: String
    let padding: CGFloat
    let radius: CGFloat
    let fill: FrameFill
    let shadow: Bool

    init?(name: String, recipe: ImageRecipe) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 48 else { return nil }
        self.name = title
        padding = recipe.padding
        radius = recipe.radius
        fill = recipe.fill
        shadow = recipe.shadow
    }

    func applying(to recipe: ImageRecipe) -> ImageRecipe {
        var updated = recipe
        updated.padding = padding
        updated.radius = radius
        updated.fill = fill
        updated.shadow = shadow
        return updated
    }

    static func read(_ data: Data) -> [Self] {
        (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
}

extension ImageTool {
    /// Single-key tools are scoped to the canvas, never global hotkeys.
    var key: String {
        switch self {
        case .move: return "v"
        case .resize: return "s"
        case .delete: return "d"
        case .arrow: return "a"
        case .line: return "l"
        case .box: return "r"
        case .circle: return "e"
        case .pen: return "p"
        case .label: return "t"
        case .cover: return "x"
        case .mosaic: return "m"
        case .blur: return "b"
        case .crop: return "c"
        }
    }
}
