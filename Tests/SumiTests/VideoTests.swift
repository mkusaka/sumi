import AVFoundation
import CoreImage
import CoreGraphics
import Foundation
import XCTest
@testable import Sumi

final class VideoTests: XCTestCase {
    func testDemoTimeline() throws {
        var plan = VideoPlan(duration: 30)
        plan.start = 2
        plan.end = 28
        plan.removeMiddle = true
        plan.cutIn = 10
        plan.cutOut = 16
        let ranges = try plan.ranges(duration: 30)
        XCTAssertEqual(ranges.reduce(0.0) { $0 + $1.upperBound - $1.lowerBound }, 20)
        XCTAssertEqual(plan.outputDuration, 20)
        XCTAssertEqual(plan.sourceTime(0), 2)
        XCTAssertEqual(plan.sourceTime(7), 9)
        XCTAssertEqual(plan.sourceTime(8), 16)
        XCTAssertEqual(plan.sourceTime(19), 27)
    }

    func testRejectEmptyOrOutOfOrderSegments() {
        var plan = VideoPlan(duration: 10)
        plan.removeMiddle = true
        plan.cutOut = plan.cutIn
        XCTAssertThrowsError(try plan.ranges(duration: 10))
        plan.removeMiddle = false
        plan.start = 10
        XCTAssertThrowsError(try plan.ranges(duration: 10))
    }

    func testSmoothZoomInSourceTime() {
        var plan = VideoPlan(duration: 5)
        plan.effectStart = 1
        plan.effectEnd = 3
        plan.zoom = 2
        XCTAssertEqual(plan.magnification(at: 0), 1)
        XCTAssertEqual(plan.magnification(at: 1.175), 1.5, accuracy: 0.0001)
        XCTAssertEqual(plan.magnification(at: 2), 2)
        XCTAssertEqual(plan.magnification(at: 3), 1)
    }

    func testAutosaveRejectsInvalidChangesWithoutLosingSavedCut() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var plan = VideoPlan(duration: 30)
        plan.removeMiddle = true
        plan.caption = "Original"
        try plan.save(to: file, duration: 30)
        let saved = try Data(contentsOf: file)
        plan.cutOut = plan.cutIn
        XCTAssertThrowsError(try plan.save(to: file, duration: 30))
        XCTAssertEqual(try Data(contentsOf: file), saved)
        let restored = try VideoPlan.read(file, duration: 30)
        XCTAssertEqual(restored.outputDuration, 20)
        XCTAssertEqual(restored.caption, "Original")
        plan = restored
        plan.caption = "Revised"
        try plan.save(to: file, duration: 30)
        XCTAssertEqual(try VideoPlan.read(file, duration: 30), plan)
    }

    func testInvalidSettingsCannotBeSaved() {
        var plan = VideoPlan(duration: 30)
        XCTAssertThrowsError(try plan.ranges(duration: .infinity))
        plan.zoom = .nan
        XCTAssertThrowsError(try plan.ranges(duration: 30))
        plan.zoom = 2
        plan.focusY = 1.1
        XCTAssertThrowsError(try plan.ranges(duration: 30))
        plan.focusY = 0
        plan.effectEnd = plan.effectStart
        XCTAssertThrowsError(try plan.ranges(duration: 30))
    }

    func testDanglingProjectLinkDoesNotBecomeAnUneditedMovie() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: file.appendingPathExtension("missing"))
        XCTAssertThrowsError(try VideoPlan.read(file, duration: 30))
        XCTAssertThrowsError(try VideoPlan(duration: 30).save(to: file, duration: 30))
    }

    func testCanvasDimensions() {
        let source = CGSize(width: 1201, height: 801)
        XCTAssertEqual(VideoPlan.Aspect.original.canvas(source), CGSize(width: 1200, height: 800))
        XCTAssertEqual(VideoPlan.Aspect.tall.canvas(source), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(VideoPlan.Aspect.wide.canvas(source), CGSize(width: 1920, height: 1080))
    }

    func testProjectRoundTripAndUnknownVersion() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var plan = VideoPlan(duration: 30)
        plan.caption = "Demo"
        try JSONEncoder().encode(plan).write(to: file)
        XCTAssertEqual(try VideoPlan.read(file, duration: 30), plan)
        plan.version = 2
        try JSONEncoder().encode(plan).write(to: file)
        XCTAssertThrowsError(try VideoPlan.read(file, duration: 30))
    }
}

extension VideoTests {
    func testExportRemovesGreenSecondAndPreservesOriginal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("fixture.mp4")
        let edits = directory.appendingPathComponent("edits.json")
        let output = directory.appendingPathComponent("render.mp4")
        try await VideoFixture.syntheticMovie(at: source)
        let original = try Data(contentsOf: source)
        var plan = VideoPlan(duration: 3)
        plan.removeMiddle = true
        plan.padding = 0.08
        plan.radius = 0.04
        try JSONEncoder().encode(plan).write(to: edits)
        try await VideoRender.export(source: source, edits: edits, to: output)
        XCTAssertEqual(try Data(contentsOf: source), original)
        let length = try await VideoRender.duration(output)
        XCTAssertEqual(length, 2, accuracy: 1.0 / 30)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let context = CIContext()
        for (index, channel) in [0, 2].enumerated() {
            let time = CMTime(value: CMTimeValue(15 + index * 30), timescale: 30)
            let (image, _) = try await generator.image(at: time)
            XCTAssertEqual(image.width, 160)
            XCTAssertEqual(image.height, 90)
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(
                CIImage(cgImage: image), toBitmap: &pixel, rowBytes: 4,
                bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            XCTAssertGreaterThan(pixel[channel], 180)
            XCTAssertLessThan(pixel[1], 80)
        }
    }
}

extension VideoTests {
    func testExportBackdropMatchesPreviewAcrossFrames() {
        var plan = VideoPlan(duration: 3)
        plan.padding = 0.15
        plan.radius = 0.1
        plan.zoom = 2
        plan.effectStart = 1
        plan.effectEnd = 2
        let size = CGSize(width: 320, height: 180)
        let preview = VideoFrame(plan: plan, size: size)
        let export = VideoFrame(plan: plan, size: size, exporting: true)
        let context = CIContext()
        func rgba(_ image: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
            context.render(image, toBitmap: &bytes, rowBytes: 320 * 4, bounds: export.canvas,
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return bytes
        }
        let red = CIImage(color: .red).cropped(to: export.canvas)
        let blue = CIImage(color: .blue).cropped(to: export.canvas)
        for (image, time) in [(red, 0.0), (blue, 1.5)] {
            let expected = rgba(preview.render(image, at: time))
            let actual = rgba(export.render(image, at: time))
            let difference = zip(expected, actual).map { abs(Int($0.0) - Int($0.1)) }.max() ?? 0
            XCTAssertLessThanOrEqual(difference, 3)
        }
    }
}

extension VideoTests {
    func testCutOnlyBypassesFiltersButKeepsTheEditedTimeline() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: source) }
        try await VideoFixture.syntheticMovie(at: source)
        var plan = VideoPlan(duration: 3)
        plan.removeMiddle = true
        let (timeline, filters) = try await VideoRender.composition(source: source, plan: plan)
        XCTAssertNil(filters)
        let duration = try await timeline.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 1.0 / 30)
        plan.caption = "Demo"
        let (_, captioned) = try await VideoRender.composition(source: source, plan: plan)
        XCTAssertNotNil(captioned)
    }
}
