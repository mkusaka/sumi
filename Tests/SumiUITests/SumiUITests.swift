import XCTest

@MainActor
final class SumiUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SumiUITest", UUID().uuidString]
        app.launch()
        return app
    }

    private func control(_ id: String, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let node = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(node.waitForExistence(timeout: 10), "Missing control: \(id)", file: file, line: line)
        return node
    }

    private func checked(_ element: XCUIElement) -> Bool {
        if let state = element.value as? NSNumber { return state.boolValue }
        return (element.value as? String) == "1"
    }

    func testPreferencesSurviveRelaunch() {
        let app = launch()
        control("settings", in: app).click()
        let audio = control("audio", in: app)
        let initial = checked(audio)
        audio.click()
        XCTAssertEqual(checked(audio), !initial)
        app.terminate()
        app.launch()
        control("settings", in: app).click()
        XCTAssertEqual(checked(control("audio", in: app)), !initial)
    }

    func testWindowCaptureEditAndDelete() {
        let app = launch()
        control("fixture", in: app).click()
        control("thumbnail", in: app).doubleClick()
        let shadow = control("image.shadow", in: app)
        XCTAssertTrue(checked(shadow))
        shadow.click()
        XCTAssertFalse(checked(shadow))
        control("image.undo", in: app).click()
        XCTAssertTrue(checked(shadow))
        control("image.redo", in: app).click()
        XCTAssertFalse(checked(shadow))
        app.terminate()
        app.launch()
        control("history-item", in: app).doubleClick()
        XCTAssertFalse(checked(control("image.shadow", in: app)))
        app.terminate()
        app.launch()
        control("delete-item", in: app).click()
        let confirm = app.buttons["Delete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        let item = app.descendants(matching: .any).matching(identifier: "history-item").firstMatch
        XCTAssertTrue(item.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        _ = control("fixture", in: app)
        XCTAssertFalse(item.exists)
    }
}
