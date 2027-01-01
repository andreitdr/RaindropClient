import SwiftUI

extension View {
    /// Has what the system draws, such as its keyboard, menus and status bar, be as light or dark as `paint`.
    func drawn(in paint: Paint) -> some View {
        #if os(iOS)
        // `preferredColorScheme` changes the whole scene on a phone, and that is where `SystemAppearance` reads what the
        // system has: "Match system" would match the app itself.
        background(WindowBrightness(dark: paint.dark).accessibilityHidden(true))
        #else
        preferredColorScheme(paint.dark ? .dark : .light)
        #endif
    }
}

#if os(iOS)
/// Makes the window it is in light or dark, with every sheet over it, and nothing outside of that window.
private struct WindowBrightness: UIViewRepresentable {
    let dark: Bool

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.style = dark ? .dark : .light }

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}
#endif
