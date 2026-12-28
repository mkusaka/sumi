import XCTest
@testable import Sumi

final class PendingTests: XCTestCase {
    private func temporaryLibrary() throws -> Library {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try Library(root: root)
    }

    func testCancelledEmptyRecordingIsRemovedOnce() throws {
        let library = try temporaryLibrary()
        let clip = try library.create(video: true)
        library.discardEmpty(clip)
        library.discardEmpty(clip)
        XCTAssertEqual(try EntryKind.read(clip.folder), .missing)
        XCTAssertFalse(library.pendingFolders.contains(clip.folder))
    }

    func testCancellationPreservesAnyPartialFileAndIgnoresForeignFolders() throws {
        let library = try temporaryLibrary()
        let clip = try library.create(video: true)
        let pending = clip.folder.appendingPathComponent("pending.mp4")
        try Data([9]).write(to: pending)
        library.discardEmpty(clip)
        XCTAssertTrue(library.pendingFolders.contains(clip.folder))
        XCTAssertEqual(try Data(contentsOf: pending), Data([9]))
        XCTAssertTrue(PendingRecordings.canReveal(pending))

        let foreign = try temporaryLibrary().create(video: true)
        library.discardEmpty(foreign)
        XCTAssertEqual(try EntryKind.read(foreign.folder), .directory)
        let image = try library.create(video: false)
        library.discardEmpty(image)
        XCTAssertEqual(try EntryKind.read(image.folder), .directory)
    }

    func testLinkedFoldersAreNotRemovedOrRevealed() throws {
        let library = try temporaryLibrary()
        let clip = try library.create(video: true)
        let other = try library.create(video: true)
        let fm = FileManager.default
        try fm.removeItem(at: clip.folder)
        try fm.createSymbolicLink(at: clip.folder, withDestinationURL: other.folder)
        library.discardEmpty(clip)
        XCTAssertEqual(try EntryKind.read(clip.folder), .other)
        XCTAssertEqual(try EntryKind.read(other.folder), .directory)
        try Data([1]).write(to: other.folder.appendingPathComponent("pending.mp4"))
        XCTAssertFalse(PendingRecordings.canReveal(clip.folder.appendingPathComponent("pending.mp4")))
    }
}
