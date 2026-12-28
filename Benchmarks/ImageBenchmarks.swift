import AppKit
import XCTest
@testable import Sumi

/// Run only in the benchmark scheme. No screen recording access or private media is needed.
final class ImageBenchmarks: XCTestCase {
    private struct Sample {
        let sequence: Int
        let source: URL
        let bytes: Data
        let output: URL
    }

    /// Encode the sequence in seven vertical stripes so a swapped, lost, or stale output fails.
    private func syntheticPNG(_ sequence: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        context.setFillColor(gray: 0, alpha: 1)
        for bit in 0 ..< 7 where sequence & (1 << bit) != 0 {
            context.fill(CGRect(x: 200 + bit * 100, y: 0, width: 100, height: 800))
        }
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    private func check(_ sample: Sample) throws {
        XCTAssertTrue(try Data(contentsOf: sample.source) == sample.bytes, "Original changed at index \(sample.sequence)")
        let image = try ImageRender.original(sample.output)
        XCTAssertEqual(image.width, 1328)
        XCTAssertEqual(image.height, 928)
        let bitmap = NSBitmapImageRep(cgImage: image)
        var decoded = 0
        for bit in 0 ..< 7 {
            let color = try XCTUnwrap(bitmap.colorAt(x: 64 + 250 + bit * 100, y: 464)?.usingColorSpace(.sRGB))
            if color.redComponent < 0.5 { decoded |= 1 << bit }
        }
        XCTAssertEqual(decoded, sample.sequence)
    }

    func testOneHundredSyntheticWindowCaptures() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        var samples: [Sample] = []
        var milliseconds: [Double] = []
        for sequence in 1 ... 100 {
            try autoreleasepool {
                let directory = root.appendingPathComponent(String(sequence))
                try manager.createDirectory(at: directory, withIntermediateDirectories: false)
                let source = directory.appendingPathComponent("original.png")
                let output = directory.appendingPathComponent("Sumi.png")
                let edits = directory.appendingPathComponent("project.json")
                let bytes = try syntheticPNG(sequence)
                let start = ProcessInfo.processInfo.systemUptime
                try bytes.write(to: source, options: .atomic)
                try ImageRender.prepareWindow(edits: edits)
                try ImageRender.export(source: source, edits: edits, to: output)
                milliseconds.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                samples.append(Sample(sequence: sequence, source: source, bytes: bytes, output: output))
            }
        }
        XCTAssertEqual(Set(samples.map(\.output)).count, 100)
        for sample in samples {
            try autoreleasepool { try check(sample) }
        }
        milliseconds.sort()
        print(String(format: "Window PNG persistence and export (100 samples): median %.1f ms, p95 %.1f ms, max %.1f ms",
                     (milliseconds[49] + milliseconds[50]) / 2, milliseconds[94], milliseconds[99]))
    }
}
