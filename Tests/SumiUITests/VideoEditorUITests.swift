import XCTest

@MainActor
final class VideoEditorUITests: XCTestCase {
    func testMiddleCutPersistsAcrossLaunches() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SumiUITest", UUID().uuidString]
        app.launch()
        element("movie-fixture", in: app).click()
        element("thumbnail", in: app).doubleClick()
        let cut = element("video.cut", in: app)
        XCTAssertTrue(cut.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertFalse(isChecked(cut))
        cut.click()
        XCTAssertTrue(isChecked(cut))
        element("video.save", in: app).click()
        _ = element("video.saved", in: app)
        app.terminate()

        app.launch()
        element("history-item", in: app).doubleClick()
        let savedCut = element("video.cut", in: app)
        XCTAssertTrue(savedCut.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertTrue(isChecked(savedCut))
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
