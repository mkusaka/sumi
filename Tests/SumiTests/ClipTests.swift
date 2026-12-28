import AppKit
import XCTest
@testable import Sumi

final class ClipTests: XCTestCase {
    private func makeClip(video: Bool) throws -> Clip {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return Clip(folder: folder, video: video, date: Date())
    }

    func testImageRenderRefreshesAfterRedactionAndRejectsCorruptEdits() async throws {
        let clip = try makeClip(video: false)
        defer { try? FileManager.default.removeItem(at: clip.folder) }
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
        let frame = try XCTUnwrap(context.makeImage())
        let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]))
        try bytes.write(to: clip.source)
        let initial = try await clip.render(freshCapture: true)
        XCTAssertEqual(try Data(contentsOf: initial), bytes)
        let loader = ThumbnailLoader()
        let (plain, _) = try await loader.read(clip)
        let (cached, _) = try await loader.read(clip)
        XCTAssertTrue(plain === cached)
        XCTAssertEqual(initial, clip.output)
        let mark = ImageMark(tool: .cover, points: [
            CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.75)
        ])
        try ImageRecipe(marks: [mark]).save(clip.edits)
        let (redacted, _) = try await loader.read(clip)
        let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage: redacted).colorAt(x: 80, y: 45)?.usingColorSpace(.sRGB))
        XCTAssertEqual(pixel.redComponent, 0, accuracy: 0.01)
        let updated = try await clip.render(freshCapture: true)
        XCTAssertEqual(updated, clip.output)
        let result = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: updated)))
        let center = try XCTUnwrap(result.colorAt(x: 80, y: 45)?.usingColorSpace(.sRGB))
        XCTAssertEqual(center.redComponent, 0, accuracy: 0.01)
        XCTAssertEqual(center.alphaComponent, 1, accuracy: 0.01)
        let previousOutput = try Data(contentsOf: updated)
        try Data("invalid".utf8).write(to: clip.edits)
        do {
            _ = try await clip.render()
            XCTFail("Corrupt edits must never return an unredacted clip.")
        } catch is DecodingError {}
        do {
            _ = try await loader.read(clip)
            XCTFail("A cached thumbnail must not hide an invalid revision.")
        } catch is DecodingError {}
        XCTAssertEqual(try Data(contentsOf: clip.output), previousOutput)
        XCTAssertEqual(try Data(contentsOf: clip.source), bytes)
    }

    func testMovieRenderReplacesUneditedCopyAfterCut() async throws {
        let clip = try makeClip(video: true)
        defer { try? FileManager.default.removeItem(at: clip.folder) }
        try await VideoFixture.syntheticMovie(at: clip.source)
        let original = try Data(contentsOf: clip.source)
        let raw = try await clip.render()
        XCTAssertEqual(raw, clip.output)
        XCTAssertEqual(try Data(contentsOf: raw), original)
        var plan = VideoPlan(duration: 3)
        plan.removeMiddle = true
        try JSONEncoder().encode(plan).write(to: clip.edits)
        let edited = try await clip.render()
        XCTAssertEqual(edited, clip.output)
        let duration = try await VideoRender.duration(edited)
        XCTAssertEqual(duration, 2, accuracy: 1.0 / 30)
        XCTAssertEqual(try Data(contentsOf: clip.source), original)
        try FileManager.default.removeItem(at: clip.edits)
        let reset = try await clip.render()
        XCTAssertEqual(try Data(contentsOf: reset), original)
    }
}
