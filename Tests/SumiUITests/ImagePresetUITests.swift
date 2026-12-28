import XCTest

@MainActor
final class ImagePresetUITests: XCTestCase {
    func testNamedFrameRestoresShadowAfterRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        app.launchEnvironment["SUMI_TEST_LIBRARY"] = root.path
        app.launchArguments = ["-SumiUITest", id]
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: root)
        }
        func element(_ identifier: String) -> XCUIElement {
            let control = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 10), "Missing " + identifier)
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5), "Not interactive: " + identifier)
            return control
        }
        func hasShadow() -> Bool {
            let value = element("image.shadow").value
            if let number = value as? NSNumber { return number.boolValue }
            return value as? String == "1"
        }

        app.launch()
        element("fixture").click()
        element("thumbnail").doubleClick()
        XCTAssertTrue(hasShadow())
        element("image.presets").click()
        let field = element("image.preset.name")
        field.click()
        field.typeText("demo")
        let save = element("image.preset.save")
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        element("image.shadow").click()
        XCTAssertFalse(hasShadow())
        app.terminate()

        app.launch()
        element("history-item").doubleClick()
        XCTAssertFalse(hasShadow())
        element("image.presets").click()
        let apply = element("image.preset.apply.demo")
        apply.click()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 5))
        XCTAssertTrue(hasShadow())
    }
}
