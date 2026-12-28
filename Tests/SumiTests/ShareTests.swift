import XCTest
@testable import Sumi

final class ShareTests: XCTestCase {
    func testStaleExportDoesNotReplaceExistingFile() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let library = try Library(root: root.appendingPathComponent("Media"))
        let clip = try library.create(video: false)
        let destination = root.appendingPathComponent("saved.png")
        try Data([0]).write(to: clip.source)
        try Data([1]).write(to: clip.output)
        try Data([2]).write(to: destination)
        try Data([3]).write(to: clip.edits)
        do {
            try await ShareService.publish(clip.output, to: destination, clip: clip, revision: nil)
            XCTFail("A stale publication should be cancelled")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: destination), Data([2]))
        try await ShareService.publish(clip.output, to: destination, clip: clip, revision: Data([3]))
        XCTAssertEqual(try Data(contentsOf: destination), Data([1]))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path).count, 2)
    }
}
