import Foundation
import XCTest
@testable import Sumi

final class RecoveryTests: XCTestCase {
    @MainActor
    func testRecoveryIndexesPlayableFilesOnceAndPreservesBrokenMedia() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let library = try Library(root: root)
        let valid = try library.create(video: true)
        let pending = valid.folder.appendingPathComponent("pending.mp4")
        try await VideoFixture.syntheticMovie(at: pending)
        let expected = try Data(contentsOf: pending)
        let broken = try library.create(video: true)
        let partial = broken.folder.appendingPathComponent("pending.mp4")
        let bytes = Data("incomplete".utf8)
        try bytes.write(to: partial)

        let recovered = try await library.recoverPending()
        XCTAssertEqual(recovered.map(\.id), [valid.id])
        XCTAssertTrue(try XCTUnwrap(recovered.first).video)
        XCTAssertEqual(try Data(contentsOf: valid.source), expected)
        XCTAssertFalse(manager.fileExists(atPath: pending.path))
        XCTAssertEqual(try Data(contentsOf: partial), bytes)
        XCTAssertFalse(manager.fileExists(atPath: broken.source.path))
        let retry = try await library.recoverPending()
        XCTAssertTrue(retry.isEmpty)
        XCTAssertEqual(try library.list().map(\.id), [valid.id])
        XCTAssertEqual(try Library(root: root).list().map(\.id), [valid.id])
    }

    @MainActor
    func testRecoverySkipsExistingOriginalsAndSymbolicLinks() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let library = try Library(root: root)
        let existing = try library.create(video: true)
        let pending = existing.folder.appendingPathComponent("pending.mp4")
        try await VideoFixture.syntheticMovie(at: pending)
        let sentinel = Data("do not overwrite".utf8)
        try sentinel.write(to: existing.source)
        let linked = try library.create(video: true)
        let link = linked.folder.appendingPathComponent("pending.mp4")
        try manager.createSymbolicLink(at: link, withDestinationURL: pending)
        let recovered = try await library.recoverPending()
        XCTAssertTrue(recovered.isEmpty)
        XCTAssertEqual(try Data(contentsOf: existing.source), sentinel)
        XCTAssertTrue(manager.fileExists(atPath: pending.path))
        XCTAssertTrue(manager.fileExists(atPath: link.path))
        XCTAssertFalse(manager.fileExists(atPath: linked.source.path))
    }
}
