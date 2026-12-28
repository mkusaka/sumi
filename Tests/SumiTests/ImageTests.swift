import AppKit
import XCTest
@testable import Sumi

final class ImageTests: XCTestCase {
    private func makeSource(in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1200, height: 800,
                                            bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let image = try XCTUnwrap(context.makeImage())
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        let source = directory.appendingPathComponent("original.png")
        try png.write(to: source)
        return source
    }

    func testWindowPaddingAndExportsKeepOriginalIntact() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let bytes = try Data(contentsOf: source)
        let edits = root.appendingPathComponent("edits.json")
        XCTAssertEqual(try ImageRender.render(source: source, edits: edits).width, 1200)
        try ImageRender.prepareWindow(edits: edits)
        for ext in ["png", "jpg"] {
            let output = root.appendingPathComponent("export.\(ext)")
            try ImageRender.export(source: source, edits: edits, to: output)
            let decoded = try ImageRender.original(output)
            XCTAssertEqual(decoded.width, 1328)
            XCTAssertEqual(decoded.height, 928)
        }
        XCTAssertThrowsError(try ImageRender.export(source: source, edits: edits, to: source))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testCropPreservesOpaqueRedactionEvenWithOverlappingBlur() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let edits = root.appendingPathComponent("edits.json")
        var recipe = ImageRecipe()
        recipe.crop = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let points = [CGPoint(x: 0.4, y: 0.4), CGPoint(x: 0.6, y: 0.6)]
        recipe.marks = [ImageMark(tool: .cover, points: points), ImageMark(tool: .blur, points: points)]
        try recipe.save(edits)
        try ImageRender.prepareWindow(edits: edits)
        let result = try ImageRender.render(source: source, edits: edits)
        XCTAssertEqual(result.width, 600)
        XCTAssertEqual(result.height, 400)
        let bitmap = NSBitmapImageRep(cgImage: result)
        let center = try XCTUnwrap(bitmap.colorAt(x: 300, y: 200)?.usingColorSpace(.sRGB))
        XCTAssertEqual(center.redComponent, 0, accuracy: 0.01)
        XCTAssertEqual(center.alphaComponent, 1, accuracy: 0.01)
        let corner = try XCTUnwrap(bitmap.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        XCTAssertEqual(corner.redComponent, 1, accuracy: 0.01)
    }

    func testUnknownRecipeVersionRefusesExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let edits = root.appendingPathComponent("edits.json")
        try ImageRecipe(version: 99).save(edits)
        XCTAssertThrowsError(try ImageRender.render(source: source, edits: edits))
    }
}
