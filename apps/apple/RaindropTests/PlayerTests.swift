import AVFoundation
import SwiftUI
import XCTest
#if os(iOS)
@testable import Raindrop
#endif

/// The system's player is in a framework that Xcode leaves out unless the project names it, and the app then ended as soon as
/// somebody played a video. Nothing of that framework is named here either, or the tests alone would bring it along.
final class PlayerTests: XCTestCase {
    @MainActor
    func testAVideoHasAPlayer() {
        let player = MoviePlayer(player: AVPlayer()).frame(width: 320, height: 180)
        #if os(macOS)
        let view = NSHostingView(rootView: player)
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize, CGSize(width: 320, height: 180))
        #else
        let view = UIHostingController(rootView: player).view!
        XCTAssertEqual(view.intrinsicContentSize, CGSize(width: 320, height: 180))
        view.layoutIfNeeded()
        #endif
    }
}
