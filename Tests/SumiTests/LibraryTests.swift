import SQLite3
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

extension LibraryTests {
    private func scratch() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testRelaunchPreservesIndexedDateAndPrunesRemovedSource() throws {
        let root = scratch()
        let library = try Library(root: root)
        let folder = try library.create(video: false).folder
        let item = Clip(folder: folder, video: false, date: Date(timeIntervalSince1970: 3600))
        try Data([1]).write(to: item.source)
        try library.index(item)
        XCTAssertEqual(try Library(root: root).list().first?.date, item.date)
        try FileManager.default.removeItem(at: item.source)
        XCTAssertTrue(try Library(root: root).list().isEmpty)
    }

    func testDamagedIndexIsPreservedAndRebuiltFromMedia() throws {
        let root = scratch()
        let folder = root.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let corrupt = Data(repeating: 0x5A, count: 4096)
        try corrupt.write(to: root.appendingPathComponent("history.sqlite"))
        let source = folder.appendingPathComponent("original.png")
        try Data([1, 2, 3]).write(to: source)
        let library = try Library(root: root)
        XCTAssertEqual(try library.list().map(\.id), [folder.lastPathComponent])
        let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("damaged-index-") })
        XCTAssertEqual(try Data(contentsOf: backup.appendingPathComponent("history.sqlite")), corrupt)
        XCTAssertEqual(try Data(contentsOf: source), Data([1, 2, 3]))
    }

    func testDuplicateRowsInDamagedIndexAreRecoveredWithoutTrapping() throws {
        let root = scratch()
        let id = UUID().uuidString
        let folder = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([7]).write(to: folder.appendingPathComponent("original.png"))
        var db: OpaquePointer?
        let path = root.appendingPathComponent("history.sqlite")
        XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
        let malformed = """
        CREATE TABLE clips(id TEXT, video INTEGER, created REAL);
        INSERT INTO clips VALUES ('\(id)', 0, 100), ('\(id)', 0, 101);
        """
        XCTAssertEqual(sqlite3_exec(db, malformed, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
        let reopened = try Library(root: root)
        XCTAssertEqual(try reopened.list().map(\.id), [id])
    }

    func testForeignAndLinkedEntriesAreNotIndexedOrDeleted() throws {
        let root = scratch()
        let own = try Library(root: root)
        let external = try Library(root: scratch()).create(video: false)
        try Data([1]).write(to: external.source)
        XCTAssertThrowsError(try own.index(external))
        XCTAssertThrowsError(try own.delete(external))
        let linked = Clip(folder: root.appendingPathComponent(UUID().uuidString), video: false, date: Date())
        try FileManager.default.createSymbolicLink(at: linked.folder, withDestinationURL: external.folder)
        XCTAssertThrowsError(try own.delete(linked))
        let image = try own.create(video: false)
        try FileManager.default.createSymbolicLink(at: image.source, withDestinationURL: external.source)
        XCTAssertThrowsError(try own.index(image))
        XCTAssertTrue(try Library(root: root).list().isEmpty)
        XCTAssertEqual(try Data(contentsOf: external.source), Data([1]))
    }

    func testExportPolicyRejectsLibraryAndAliases() throws {
        let root = scratch()
        let library = try Library(root: root)
        let item = try library.create(video: false)
        let other = try library.create(video: true)
        let alias = scratch()
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertThrowsError(try item.checkedExportDestination(other.source))
        XCTAssertThrowsError(try item.checkedExportDestination(alias.appendingPathComponent("test.png")))
        XCTAssertNoThrow(try item.checkedExportDestination(scratch()))
    }

    func testRevisionMismatchAndUnreadableRecipeFailClosed() throws {
        let clip = try Library(root: scratch()).create(video: false)
        try Data([1]).write(to: clip.source)
        let revision = try clip.revision()
        XCTAssertNil(revision)
        try Data([2]).write(to: clip.edits)
        XCTAssertThrowsError(try clip.checkRevision(revision))
        try FileManager.default.removeItem(at: clip.edits)
        try FileManager.default.createSymbolicLink(at: clip.edits, withDestinationURL: scratch())
        XCTAssertThrowsError(try clip.revision())
    }

    func testBulkImportValidatesChildrenAndPreservesMediaKindsAndCreationDates() throws {
        let root = scratch()
        let library = try Library(root: root)
        let manager = FileManager.default
        var expected = [String: Bool]()
        var dates = [String: Date]()
        for index in 0 ..< 32 {
            let clip = try library.create(video: index.isMultiple(of: 2))
            try Data([1]).write(to: clip.source)
            switch index {
            case 0:
                try manager.createSymbolicLink(at: clip.edits, withDestinationURL: scratch())
            case 1:
                try Data([2]).write(to: clip.folder.appendingPathComponent("original.mp4"))
            default:
                expected[clip.id] = clip.video
                dates[clip.id] = try clip.folder.resourceValues(forKeys: [.creationDateKey]).creationDate
            }
        }
        let clips = try Library(root: root).list()
        XCTAssertEqual(Set(clips.map(\.id)), Set(expected.keys))
        for clip in clips {
            XCTAssertEqual(clip.video, expected[clip.id])
            let birth = try XCTUnwrap(dates[clip.id])
            XCTAssertEqual(clip.date.timeIntervalSince1970, birth.timeIntervalSince1970, accuracy: 0.001)
        }
    }
}
