import XCTest
@testable import Sumi

final class StorageTests: XCTestCase {
    private func item(_ id: String, _ date: TimeInterval, _ bytes: Int64) -> StorageItem {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        return StorageItem(clip: Clip(folder: folder, video: false, date: Date(timeIntervalSince1970: date)),
                           bytes: bytes)
    }

    func testDefaultsKeepAllCaptures() {
        let plan = CleanupPlan([item("a", 1, 90)], before: nil, target: nil)
        XCTAssertTrue(plan.items.isEmpty)
        XCTAssertEqual(plan.total, 90)
        XCTAssertEqual(plan.removed, 0)
    }

    func testAgeIsExclusiveAndSortedOldestFirst() {
        let clips = [item("new", 3, 8), item("old", 1, 5), item("middle", 2, 3)]
        let plan = CleanupPlan(clips, before: Date(timeIntervalSince1970: 2), target: nil)
        XCTAssertEqual(plan.items.map(\.id), ["old"])
        XCTAssertEqual(plan.removed, 5)
    }

    func testStorageTargetStopsOnExactLimitAndBreaksTiesByID() {
        let clips = [item("b", 1, 8), item("a", 1, 5), item("c", 2, 3)]
        let plan = CleanupPlan(clips, before: nil, target: 11)
        XCTAssertEqual(plan.items.map(\.id), ["a"])
        XCTAssertEqual(plan.total - plan.removed, 11)
    }

    func testRulesCombineWithoutDoubleCounting() {
        let clips = [item("b", 2, 8), item("a", 1, 5), item("c", 3, 3)]
        let plan = CleanupPlan(clips, before: Date(timeIntervalSince1970: 2), target: 6)
        XCTAssertEqual(plan.items.map(\.id), ["a", "b"])
        XCTAssertEqual(plan.removed, 13)
    }
}
