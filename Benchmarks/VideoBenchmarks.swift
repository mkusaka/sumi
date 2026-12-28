import AVFoundation
import CoreImage
import XCTest
@testable import Sumi

/// Opt-in integration benchmark. The synthetic input is 160 by 90 at 30 fps.
final class VideoBenchmarks: XCTestCase {
    private let context = CIContext()

    func testProductDemoLandscapeAndPortrait() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("demo.mp4")
        try await VideoFixture.syntheticMovie(at: source, demo: true)
        let inputDuration = try await VideoRender.duration(source)
        XCTAssertEqual(inputDuration, 30, accuracy: 1.0 / 30)
        let original = try Data(contentsOf: source)
        var plan = VideoPlan(duration: inputDuration)
        plan.start = 2
        plan.end = 28
        plan.removeMiddle = true
        plan.cutIn = 10
        plan.cutOut = 16
        plan.effectStart = 17
        plan.effectEnd = 20
        plan.zoom = 2
        plan.caption = "Demo"
        plan.padding = 0.1
        plan.dark = true
        for aspect in [VideoPlan.Aspect.wide, .tall] {
            plan.aspect = aspect
            let output = root.appendingPathComponent(aspect == .wide ? "wide.mp4" : "tall.mp4")
            let start = ContinuousClock.now
            try await VideoRender.export(source: source, plan: plan, to: output)
            let elapsed = start.duration(to: .now)
            print("Exported 20s at \(aspect.rawValue) in \(elapsed)")
            XCTAssertEqual(try Data(contentsOf: source), original)
            let length = try await VideoRender.duration(output)
            XCTAssertEqual(length, 20, accuracy: 1.0 / 30)
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            // The middle green section must disappear. The cut lands at output second 8.
            let before = try await frame(generator, second: 7)
            let after = try await frame(generator, second: 8)
            let zoomed = try await frame(generator, second: 10)
            XCTAssertEqual(before.extent.size, aspect == .wide
                ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920))
            XCTAssertGreaterThan(sample(before, x: 0.5)[0], 180)
            XCTAssertGreaterThan(sample(after, x: 0.5)[2], 180)
            // At 2x the white fiducial crosses x = 73% of either canvas.
            XCTAssertLessThan(sample(after, x: 0.73)[1], 80)
            XCTAssertGreaterThan(sample(zoomed, x: 0.73)[1], 180)
            XCTAssertLessThan(captionBrightness(after), 90)
            XCTAssertGreaterThan(captionBrightness(zoomed), 160)
        }
    }

    private func frame(_ generator: AVAssetImageGenerator, second: Int) async throws -> CIImage {
        let time = CMTime(value: CMTimeValue(second * 30 + 15), timescale: 30)
        let (image, _) = try await generator.image(at: time)
        return CIImage(cgImage: image)
    }

    private func sample(_ image: CIImage, x: CGFloat) -> [UInt8] {
        let bounds = CGRect(x: floor(image.extent.width * x), y: floor(image.extent.midY), width: 1, height: 1)
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: bounds,
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return bytes
    }

    private func captionBrightness(_ image: CIImage) -> UInt8 {
        let rect = CGRect(x: image.extent.width * 0.25, y: image.extent.height * 0.075,
                          width: image.extent.width * 0.5, height: image.extent.height * 0.07)
        let brightest = image.applyingFilter("CIAreaMaximum", parameters: [
            kCIInputExtentKey: CIVector(cgRect: rect)
        ])
        return sample(brightest, x: 0)[1]
    }
}
