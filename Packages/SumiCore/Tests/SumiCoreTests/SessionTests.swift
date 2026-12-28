import CoreGraphics
import Foundation
import XCTest
import SumiCore

final class SessionTests: XCTestCase {
    func testRecordingOwnsTheSessionUntilFinalization() {
        var session = CaptureSession<String>()
        XCTAssert(!session.begin(video: true))
        session.finish()
        XCTAssert(session.begin(video: true))
        XCTAssert(!session.begin(video: false))
        let date = Date()
        session.didStart("movie", at: date)
        XCTAssert(session.started == date)
        XCTAssert(session.requestStop() == "movie")
        XCTAssert(session.requestStop() == nil)
        XCTAssert(!session.begin(video: true))
        session.finish()
        XCTAssert(session.begin(video: false))
        XCTAssert(session.requestStop() == nil)
    }

    func testFailureDoesNotRestoreAStaleRecording() {
        var session = CaptureSession<Int>()
        session.finish()
        XCTAssert(session.begin(video: true))
        session.finish()
        session.didStart(42)
        XCTAssert(session.phase == .idle)
        XCTAssert(session.started == nil)
    }

    func testPreviewStaysOnSecondaryDisplay() {
        let screen = CGRect(x: -1200, y: 20, width: 1200, height: 780)
        let size = CGSize(width: 250, height: 180)
        for corner in PreviewCorner.allCases {
            for index in 0 ... 2 {
                let origin = corner.origin(in: screen, size: size, index: index)
                XCTAssert(screen.contains(CGRect(origin: origin, size: size)))
            }
        }
        XCTAssert(PreviewCorner.bottomLeft.origin(in: screen, size: size, index: 0) == CGPoint(x: -1184, y: 36))
    }
}
