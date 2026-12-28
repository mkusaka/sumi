import XCTest
@testable import Sumi

final class ShortcutTests: XCTestCase {
    private let fallback = (2 ... 6).map { Shortcut(modifiers: .controlShift, digit: $0) }

    func testStandardProfileAlwaysUsesCommandShift() throws {
        let saved = try JSONEncoder().encode(fallback)
        let result = Shortcut.profile(standard: true, stored: saved)
        XCTAssertEqual(result.map(\.digit), [2, 3, 4, 5, 6])
        XCTAssertTrue(result.allSatisfy { $0.modifiers == .commandShift })
    }

    func testCustomProfilePreservesActionOrderAndAllowsRepeatedDigitsWithDifferentModifiers() throws {
        var profile = fallback
        profile[0] = Shortcut(modifiers: .controlOption, digit: 3)
        profile[4] = Shortcut(modifiers: .commandOptionShift, digit: 0)
        let saved = try JSONEncoder().encode(profile)
        XCTAssertEqual(Shortcut.profile(standard: false, stored: saved), profile)
    }

    func testInvalidStoredDataFallsBackWithoutRegisteringAnyKeys() throws {
        XCTAssertEqual(Shortcut.profile(standard: false, stored: nil), fallback)
        XCTAssertEqual(Shortcut.profile(standard: false, stored: Data("broken".utf8)), fallback)
        let partial = Array(fallback.dropLast())
        let duplicate = partial + [fallback[0]]
        let negative = partial + [Shortcut(modifiers: .controlShift, digit: -1)]
        let outOfRange = partial + [Shortcut(modifiers: .controlShift, digit: 10)]
        for profile in [partial, duplicate, negative, outOfRange] {
            let saved = try JSONEncoder().encode(profile)
            XCTAssertEqual(Shortcut.profile(standard: false, stored: saved), fallback)
        }
    }
}
