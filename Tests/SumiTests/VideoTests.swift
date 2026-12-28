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

enum VideoFixture {
    // Each second is a distinct solid color so that cuts can be verified by decoding the result.
    static func syntheticMovie(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 90
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160,
            kCVPixelBufferHeightKey as String: 90
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: attributes
        )
        guard writer.canAdd(input) else { throw VideoIssue.exportFailed }
        writer.add(input)
        guard writer.startWriting() else { throw VideoIssue.exportFailed }
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let colors = [CIColor.red, CIColor.green, CIColor.blue]
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 90)
        let timeout = ContinuousClock.now.advanced(by: .seconds(20))
        for index in 0 ..< 90 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < timeout else {
                    throw VideoIssue.exportFailed
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            XCTAssertEqual(status, kCVReturnSuccess)
            let pixels = try XCTUnwrap(buffer)
            context.render(CIImage(color: colors[index / 30]).cropped(to: bounds), to: pixels)
            let time = CMTime(value: CMTimeValue(index), timescale: 30)
            guard adaptor.append(pixels, withPresentationTime: time) else { throw VideoIssue.exportFailed }
        }
        writer.endSession(atSourceTime: CMTime(value: 3, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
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
