import XCTest

@MainActor
final class VideoEditorUITests: XCTestCase {
    func testMiddleCutPersistsAcrossLaunches() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: root)
        }
        app.launchEnvironment["SUMI_TEST_LIBRARY"] = root.path
        app.launchArguments = ["-SumiUITest", id]
        app.launch()
        element("movie-fixture", in: app).click()
        element("thumbnail", in: app).doubleClick()
        let cut = element("video.cut", in: app)
        XCTAssertTrue(cut.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertFalse(isChecked(cut))
        XCTAssertTrue(cut.wait(for: \.isHittable, toEqual: true, timeout: 10))
        cut.click()
        XCTAssertTrue(isChecked(cut))
        // A valid edit must survive termination even if Save Edits was never pressed.
        _ = element("video.length", in: app)
        let edits = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { UUID(uuidString: $0.lastPathComponent) != nil }).appendingPathComponent("project.json")
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let data = try? Data(contentsOf: edits),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return json["removeMiddle"] as? Bool == true
        }, object: nil)
        wait(for: [saved], timeout: 10)
        app.terminate()

        app.launch()
        element("history-item", in: app).doubleClick()
        let savedCut = element("video.cut", in: app)
        XCTAssertTrue(savedCut.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(isChecked(savedCut))
        element("video.save", in: app).click()
        _ = element("video.saved", in: app)
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let item = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 30), "Missing: " + identifier)
        return item
    }

    private func isChecked(_ element: XCUIElement) -> Bool {
        if let value = element.value as? NSNumber { return value.boolValue }
        return element.value as? String == "1"
    }
}
