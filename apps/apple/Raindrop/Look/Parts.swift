import SwiftUI

/// A button that is only a drawing.
struct SymbolButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 16
    /// The side of the square that can be pressed.
    #if os(macOS)
    var room: CGFloat = 32
    #else
    var room: CGFloat = 44
    #endif
    let press: () -> Void
    @Environment(\.colors) private var colors
    @Environment(\.isEnabled) private var isEnabled
    @State private var isUnderPointer = false

    init(symbol: String, label: String, size: CGFloat = 16, room: CGFloat? = nil, press: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.size = size
        if let room { self.room = room }
        self.press = press
    }

    init(_ button: PageButton, size: CGFloat = 16, room: CGFloat? = nil, press: @escaping () -> Void) {
        self.init(
            symbol: button.icon?.symbol ?? "questionmark", label: button.label, size: size, room: room, press: press
        )
    }

    var body: some View {
        Button(action: press) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: room, height: room)
                .background(colors.ink.opacity(isUnderPointer ? 0.08 : 0), in: .circle)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(colors.muted)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { isUnderPointer = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// What stands for a member.
struct AvatarView: View {
    let avatar: Avatar
    var size: CGFloat = 36

    var body: some View {
        Text(avatar.initial)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(argb: avatar.tone), in: .circle)
            .accessibilityHidden(true)
    }
}
