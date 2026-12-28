import XCTest
@testable import Sumi

final class LibraryTests: XCTestCase {
    func testIndexRecoveryAndRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let item = try library.create(video: false)
        try Data([1]).write(to: item.source)
        _ = try library.create(video: true)
        let reopened = try Library(root: root)
        XCTAssertEqual(try reopened.list().map(\.id), [item.id])
        try reopened.delete(item)
        XCTAssertTrue(try library.list().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.source.path))
    }
}
