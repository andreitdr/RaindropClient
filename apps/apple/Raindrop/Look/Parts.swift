import SwiftUI

extension EnvironmentValues {
    /// Another colour for the buttons that are only a drawing.
    @Entry var symbolInk: Color?
}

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
    @Environment(\.symbolInk) private var ink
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
        .foregroundStyle(ink ?? colors.muted)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { isUnderPointer = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// What stands for a member: their picture, or the first letter of their name.
struct AvatarView: View {
    let avatar: Avatar
    var size: CGFloat = 36
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if let picture = avatar.picture.flatMap(app.picture) {
                Image(decorative: picture, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                Text(avatar.initial).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .background(Color(argb: avatar.tone))
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// With a mark that says whether they are there.
struct PresentAvatar: View {
    let avatar: Avatar
    let isOnline: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        AvatarView(avatar: avatar, size: 32)
            .opacity(isOnline ? 1 : 0.5)
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(isOnline ? colors.online : colors.muted.opacity(0.5))
                    .frame(width: 6, height: 6)
                    .padding(2)
                    .background(colors.sidebar, in: .circle)
            }
    }
}

/// Something here was not read.
struct UnreadMark: View {
    @Environment(\.colors) private var colors

    var body: some View { Circle().fill(colors.attention).frame(width: 8, height: 8) }
}
