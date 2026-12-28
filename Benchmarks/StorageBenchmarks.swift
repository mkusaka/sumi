import XCTest
@testable import Sumi

/// Run separately on a quiet Mac. Media payloads are intentionally minimal:
/// this measures index I/O and metadata reconciliation, not image decoding.
final class StorageBenchmarks: XCTestCase {
    func testTenThousandCaptures() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let count = 10_000
        for index in 0 ..< count {
            try autoreleasepool {
                let folder = root.appendingPathComponent(UUID().uuidString)
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
                let name = index.isMultiple(of: 5) ? "original.mp4" : "original.png"
                try Data([1]).write(to: folder.appendingPathComponent(name))
            }
        }

        let start = ContinuousClock.now
        let expected = try Library(root: root).list().map(\.id)
        print("Storage: initial import and listing of \(count) items took \(start.duration(to: .now))")
        XCTAssertEqual(Set(expected).count, count)

        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTClockMetric()], options: options) {
            do {
                let index = try Library(root: root)
                let actual = try index.list().map(\.id)
                XCTAssertEqual(actual, expected)
            } catch {
                XCTFail("History reconciliation failed: \(error.localizedDescription)")
            }
        }
    }
}
