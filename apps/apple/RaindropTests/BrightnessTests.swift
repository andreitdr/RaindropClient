#if os(iOS)
import SwiftUI
import XCTest
@testable import Raindrop

/// The theme once changed the whole scene, where the app reads what the system has. "Match system" then matched the app.
final class BrightnessTests: XCTestCase {
    @MainActor
    func testAThemeChangesTheWindowAndNotWhatTheSystemHas() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let system = scene.traitCollection.userInterfaceStyle
        let window = UIWindow(windowScene: scene)
        for dark in [true, false, true] {
            var paint = Paint()
            paint.dark = dark
            window.rootViewController = UIHostingController(rootView: Text(verbatim: "Theme").drawn(in: paint))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(window.traitCollection.userInterfaceStyle, dark ? .dark : .light)
            XCTAssertEqual(scene.traitCollection.userInterfaceStyle, system)
        }
    }
}
#endif
