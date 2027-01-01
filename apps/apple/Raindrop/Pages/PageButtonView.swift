import SwiftUI

struct PageButtonView: View {
    let button: PageButton
    /// Whether what it does is under way.
    let isBusy: Bool
    /// Whether it is as wide as the page.
    let fills: Bool
    let press: () -> Void

    var body: some View {
        Button(role: button.isDangerous ? .destructive : nil, action: press) {
            HStack(spacing: Gap.s) {
                if isBusy, button.style == .main {
                    ProgressView().controlSize(.small)
                } else if let icon = button.icon {
                    Image(systemName: icon.symbol)
                }
                Text(button.label)
            }
            .frame(maxWidth: fills ? .infinity : nil)
        }
        .buttonStyle(RaindropButtonStyle(look: button.style))
        .disabled(!button.enabled)
        #if os(macOS)
        // On a phone the return key goes from field to field first.
        .keyboardShortcut(button.style == .main ? .defaultAction : nil)
        #endif
    }
}

extension PageButton {
    var isDangerous: Bool { style == .danger || style == .quietDanger }
}

/// The app's own buttons, in the theme's colours.
struct RaindropButtonStyle: ButtonStyle {
    let look: PageButtonStyle
    @Environment(\.colors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @State private var isUnderPointer = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Corner.control)
        configuration.label
            .type(.label)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, isQuiet ? Gap.m : Gap.l)
            .padding(.vertical, Gap.m)
            #if os(macOS)
            // Sized for a pointer rather than a finger.
            .padding(.vertical, -Gap.xs)
            #endif
            .foregroundStyle(ink)
            .tint(ink)
            .background(ground, in: shape)
            .overlay { if look == .outlined { shape.strokeBorder(isEnabled ? colors.outline : colors.hairline) } }
            .overlay { shape.fill(colors.ink.opacity(configuration.isPressed ? 0.12 : isUnderPointer ? 0.06 : 0)) }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(shape)
            .onHover { isUnderPointer = $0 }
            .animation(.quick, value: configuration.isPressed)
            .animation(.quick, value: isUnderPointer)
    }

    private var isQuiet: Bool { look == .quiet || look == .quietDanger }

    private var ink: Color {
        switch look {
        case .main: colors.onAccent
        case .danger: colors.onError
        case .outlined: colors.ink
        case .quiet: colors.accent
        case .quietDanger: colors.error
        }
    }

    private var ground: Color {
        switch look {
        case .main: colors.accent
        case .danger: colors.error
        case .outlined, .quiet, .quietDanger: .clear
        }
    }
}
