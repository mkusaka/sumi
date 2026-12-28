import AVFoundation
import ImageIO
import XCTest

@MainActor
final class SumiDeviceTests: XCTestCase {
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func directory(_ id: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
    }

    private func original(_ name: String, in id: UUID) throws -> URL {
        let folders = try FileManager.default.contentsOfDirectory(at: directory(id), includingPropertiesForKeys: nil)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
        XCTAssertEqual(folders.count, 1)
        return try XCTUnwrap(folders.first).appendingPathComponent(name)
    }

    private func launch(_ id: UUID) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["SUMI_TEST_LIBRARY"] = directory(id).path
        app.launchArguments = ["-SumiDeviceTest", id.uuidString, "-standard", "NO"]
        app.launch()
        XCTAssertTrue(element("settings", in: app).waitForExistence(timeout: 15))
        XCTAssertFalse(element("history-item", in: app).exists)
        return app
    }

    func testDisplayShortcutAndPersistence() throws {
        let id = UUID()
        let app = launch(id)
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: directory(id))
        }
        app.typeKey("3", modifierFlags: [.control, .shift])
        let thumbnail = element("thumbnail", in: app)
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 15))
        thumbnail.doubleClick()
        XCTAssertTrue(element("image.canvas", in: app).waitForExistence(timeout: 10))
        let url = try original("original.png", in: id)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertGreaterThan(image.height, 0)
        app.terminate()
        app.launch()
        let item = element("history-item", in: app)
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.doubleClick()
        XCTAssertTrue(element("image.canvas", in: app).waitForExistence(timeout: 10))
    }

    func testRecordingShortcutAndFinalization() async throws {
        let id = UUID()
        let app = launch(id)
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: directory(id))
        }
        app.typeKey("2", modifierFlags: [.control, .shift])
        let stop = element("stop-recording", in: app)
        XCTAssertTrue(stop.waitForExistence(timeout: 15))
        // Require a sustained recording interval before stopping, even on fast machines.
        XCTAssertFalse(stop.waitForNonExistence(timeout: 3))
        app.typeKey("2", modifierFlags: [.control, .shift])
        let thumbnail = element("thumbnail", in: app)
        XCTAssertTrue(thumbnail.waitForExistence(timeout: 40))
        XCTAssertFalse(stop.exists)
        let url = try original("original.mp4", in: id)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0)
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: .zero)
        XCTAssertGreaterThan(frame.image.width, 0)
        XCTAssertGreaterThan(frame.image.height, 0)
        thumbnail.doubleClick()
        XCTAssertTrue(element("video.preview", in: app).waitForExistence(timeout: 10))
    }
}
