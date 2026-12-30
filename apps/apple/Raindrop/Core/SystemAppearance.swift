#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Whether the system is in its dark appearance, whatever the window is drawn in: a theme of the person's own decides
/// that.
@MainActor
final class SystemAppearance {
    #if os(macOS)
    private let watching: NSKeyValueObservation

    init(_ tell: @escaping @Sendable (Bool) -> Void) {
        watching = NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) { app, _ in
            MainActor.assumeIsolated {
                tell(app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            }
        }
    }
    #else
    init(_ tell: @escaping @Sendable (Bool) -> Void) {
        tell(UITraitCollection.current.userInterfaceStyle == .dark)
        // The scene has the system's own, and the window in it the theme's.
        NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) {
            let scene = $0.object as? UIWindowScene
            MainActor.assumeIsolated {
                guard let scene else { return }
                tell(scene.traitCollection.userInterfaceStyle == .dark)
                scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (scene: UIWindowScene, _) in
                    tell(scene.traitCollection.userInterfaceStyle == .dark)
                }
            }
        }
    }
    #endif
}
