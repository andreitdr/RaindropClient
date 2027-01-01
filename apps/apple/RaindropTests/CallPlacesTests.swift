#if os(macOS)
import AppKit
import XCTest

/// Where a Mac shows a call, by its screens and by whether the system does it.
final class CallPlacesTests: XCTestCase {
    private let notch = NotchPlace(screen: NSRect(x: 0, y: 0, width: 1512, height: 982), width: 185, height: 32)

    private func places(_ screens: [NotchPlace?], isShownBySystem: Bool = false) -> CallPlaces {
        CallPlaces(isShownBySystem: isShownBySystem, screens: screens)
    }

    func testTheSystemsPlaceIsTheOnlyOne() {
        for screens in [[notch], [nil], [nil, notch]] {
            let places = places(screens, isShownBySystem: true)
            XCTAssertNil(places.notch)
            XCTAssertFalse(places.isInMenuBar)
        }
    }

    func testAMacBookHasAnIsland() {
        XCTAssertEqual(places([notch]).notch, notch)
        XCTAssertFalse(places([notch]).isInMenuBar)
    }

    func testAMacWithoutANotchHasAPill() {
        for screens in [[nil], [nil, nil], []] as [[NotchPlace?]] {
            XCTAssertNil(places(screens).notch)
            XCTAssertTrue(places(screens).isInMenuBar)
        }
    }

    func testAMacBookWithAnotherScreenHasBoth() {
        for screens in [[nil, notch], [notch, nil]] {
            XCTAssertEqual(places(screens).notch, notch)
            XCTAssertTrue(places(screens).isInMenuBar)
        }
    }
}
#endif
