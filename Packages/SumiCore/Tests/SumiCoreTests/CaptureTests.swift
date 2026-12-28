import CoreGraphics
import XCTest
import SumiCore

final class CaptureTests: XCTestCase {
    func testDragDirectionAndClipping() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let inside = CGPoint(x: 125.4, y: 95.3)
        let outside = CGPoint(x: -20, y: 350)
        let expected = CGRect(x: 0, y: 95, width: 126, height: 205)
        XCTAssertEqual(CaptureGeometry.region(from: inside, to: outside, within: bounds), expected)
        XCTAssertEqual(CaptureGeometry.region(from: outside, to: inside, within: bounds), expected)
    }

    func testScreenAboveAndLeftOfPrimary() {
        let primary = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let upper = CGRect(x: -500, y: 800, width: 1440, height: 900)
        XCTAssertEqual(CaptureGeometry.displayOrigin(primary, primary: primary), .zero)
        XCTAssertEqual(CaptureGeometry.displayOrigin(upper, primary: primary), CGPoint(x: -500, y: -900))
    }

    func testStillsKeepNativeResolution() {
        let points = CGSize(width: 2560, height: 1440)
        let result = CaptureGeometry.outputSize(points, pixels: 2, video: false)
        XCTAssertEqual(result, CGSize(width: 5120, height: 2880))
    }

    func testVideoUsesEvenDimensionsWithinEncoderLimits() {
        let odd = CGSize(width: 1333, height: 991)
        XCTAssertEqual(CaptureGeometry.outputSize(odd, pixels: 1, video: true), CGSize(width: 1332, height: 990))
        let portrait = CGSize(width: 1440, height: 2560)
        XCTAssertEqual(CaptureGeometry.outputSize(portrait, pixels: 2, video: true), CGSize(width: 2160, height: 3840))
        let small = CGSize(width: 2, height: 3)
        XCTAssertEqual(CaptureGeometry.outputSize(small, pixels: 1, video: true), CGSize(width: 2, height: 2))
    }
}
