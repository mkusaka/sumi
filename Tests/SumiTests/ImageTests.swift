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

extension ImageTests {
    func testFramePresetRoundTripNeverReplacesCropOrRedactions() throws {
        let crop = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.6)
        let points = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.4, y: 0.4)]
        let redacted = ImageRecipe(crop: crop, marks: [ImageMark(tool: .cover, points: points)])
        var source = ImageRecipe.window
        source.marks = [ImageMark(tool: .label, points: points, text: "private caption")]
        let entry = try XCTUnwrap(ImagePreset(name: "  Demo  ", recipe: source))
        let encoded = try JSONEncoder().encode([entry])
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("private caption"))
        let saved = try XCTUnwrap(ImagePreset.read(encoded).first)
        XCTAssertEqual(saved.name, "Demo")
        let result = saved.applying(to: redacted)
        XCTAssertEqual(result.padding, 0.08)
        XCTAssertEqual(result.crop, crop)
        XCTAssertEqual(result.marks.first?.tool, .cover)
        XCTAssertEqual(result.marks.first?.points, points)
        XCTAssertNil(ImagePreset(name: "   ", recipe: source))
    }

    func testDanglingRecipeCannotExposeOriginal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let edits = root.appendingPathComponent("edits.json")
        try FileManager.default.createSymbolicLink(at: edits, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertThrowsError(try ImageRender.render(source: source, edits: edits))
    }

    func testInvalidRedactionStopsExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let edits = root.appendingPathComponent("edits.json")
        let destination = root.appendingPathComponent("export.png")
        try ImageRecipe(marks: [ImageMark(tool: .cover, points: [])]).save(edits)
        XCTAssertThrowsError(try ImageRender.export(source: source, edits: edits, to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testBlurCannotSpreadCoveredContentOutsideMask() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128,
                                             bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 32, y: 32, width: 64, height: 64))
        let source = try XCTUnwrap(context.makeImage())
        let recipe = ImageRecipe(marks: [
            ImageMark(tool: .blur, points: [.zero, CGPoint(x: 1, y: 1)]),
            ImageMark(tool: .cover, points: [CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.75)])
        ])
        let result = try ImageRender.compose(source, recipe: recipe)
        let bitmap = NSBitmapImageRep(cgImage: result)
        let neighbor = try XCTUnwrap(bitmap.colorAt(x: 31, y: 64)?.usingColorSpace(.sRGB))
        XCTAssertEqual(neighbor.redComponent, 0, accuracy: 0.01)
    }

    func testWorkerLoadsAndRendersSavedEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let edits = root.appendingPathComponent("edits.json")
        let worker = ImageWorker()
        try ImageRender.prepareWindow(edits: edits)
        let (image, recipe) = try await worker.load(source, edits: edits)
        let preview = try await worker.preview(image, recipe: recipe)
        XCTAssertEqual(preview.pixels.width, 1328)
        let output = root.appendingPathComponent("output.png")
        try await worker.export(source: source, edits: edits, to: output, preview: preview)
        XCTAssertEqual(try ImageRender.original(output).width, preview.pixels.width)
    }
}

extension ImageTests {
    func testEveryImageToolHasDistinctSingleLetterShortcut() {
        let keys = ImageTool.allCases.map(\.key)
        XCTAssertEqual(keys.count, Set(keys).count)
        XCTAssertTrue(keys.allSatisfy { $0.count == 1 && $0.first?.isLetter == true })
    }
}

extension ImageTests {
    func testCachedPreviewCannotReplaceOutputAfterRedactionOrSourceChange() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let other = try makeSource(in: root.appendingPathComponent("other"))
        let edits = root.appendingPathComponent("edits.json")
        let destination = root.appendingPathComponent("export.png")
        let previous = Data([0, 1])
        try previous.write(to: destination)
        let worker = ImageWorker()
        let (image, recipe) = try await worker.load(source, edits: edits)
        let old = try await worker.preview(image, recipe: recipe)
        XCTAssertThrowsError(try ImageRender.export(source: other, edits: edits, to: destination, preview: old))
        let cover = ImageMark(tool: .cover, points: [.zero, CGPoint(x: 1, y: 1)])
        let redacted = ImageRecipe(marks: [cover])
        try redacted.save(edits)
        XCTAssertThrowsError(try ImageRender.export(source: source, edits: edits, to: destination, preview: old))
        XCTAssertEqual(try Data(contentsOf: destination), previous)
        let current = try await worker.preview(image, recipe: redacted)
        try await worker.export(source: source, edits: edits, to: destination, preview: current)
        let pixels = NSBitmapImageRep(cgImage: try ImageRender.original(destination))
        let sample = try XCTUnwrap(pixels.colorAt(x: 600, y: 400)?.usingColorSpace(.sRGB))
        XCTAssertEqual(sample.redComponent, 0, accuracy: 0.01)
        XCTAssertEqual(sample.alphaComponent, 1, accuracy: 0.01)
    }

    func testTransparentPreviewStillFlattensForJPEG() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try makeSource(in: root)
        let edits = root.appendingPathComponent("edits.json")
        let destination = root.appendingPathComponent("export.jpg")
        try ImageRecipe(padding: 0.1).save(edits)
        let worker = ImageWorker()
        let (image, recipe) = try await worker.load(source, edits: edits)
        let preview = try await worker.preview(image, recipe: recipe)
        try await worker.export(source: source, edits: edits, to: destination, preview: preview)
        let pixels = NSBitmapImageRep(cgImage: try ImageRender.original(destination))
        let sample = try XCTUnwrap(pixels.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        XCTAssertEqual(sample.redComponent, 1, accuracy: 0.02)
    }
}
