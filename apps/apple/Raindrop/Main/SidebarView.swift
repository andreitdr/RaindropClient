import SwiftUI

/// A server's channels, under its name and above the person's own.
struct SidebarView: View {
    let server: ServerModel
    /// Something was opened, so whatever covers it can go.
    let close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        let sidebar = server.sidebar.value
        VStack(spacing: 0) {
            title(sidebar.title, reports: sidebar.reports)
            list(sidebar.list).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let call = app.bars.value.call { CallBarView(bar: call).padding([.horizontal, .top], Gap.s) }
            PersonPanel(person: sidebar.person) { server.view.press(button: "profile") }
        }
        .background(colors.sidebar)
        .foregroundStyle(colors.ink)
    }

    private func title(_ title: String, reports: Badge?) -> some View {
        Button { server.view.press(button: "settings") } label: {
            HStack {
                Text(title).place(.title).lineLimit(1)
                Spacer(minLength: Gap.s)
                if let reports {
                    HStack(spacing: Gap.xs) {
                        Image(systemName: PageIcon.flag.symbol).imageScale(.small)
                        Text(reports.label).type(.labelSmall)
                    }
                    .foregroundStyle(colors.muted)
                    .accessibilityElement()
                    .accessibilityLabel(reports.description)
                }
                Image(systemName: PageIcon.settings.symbol).foregroundStyle(colors.muted)
            }
            .padding(.horizontal, Gap.s)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding([.horizontal, .top], Gap.s)
        .accessibilityHint("Server settings")
    }

    @ViewBuilder private func list(_ list: SidebarList) -> some View {
        switch list {
        case .waiting:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(text, button):
            VStack(alignment: .leading, spacing: Gap.s) {
                Text(text).type(.bodySmall).foregroundStyle(colors.error)
                PageButtonView(button: button, isBusy: false, fills: false) { server.view.press(button: button.id) }
            }
            .padding(Gap.l)
            .frame(maxHeight: .infinity)
        case let .empty(text, buttons):
            VStack(alignment: .leading, spacing: Gap.s) {
                Text(text).type(.bodySmall).foregroundStyle(colors.muted).padding(.bottom, Gap.xs)
                ForEach(buttons, id: \.id) { button in
                    PageButtonView(button: button, isBusy: false, fills: false) { server.view.press(button: button.id) }
                }
            }
            .padding(Gap.l)
        case let .channels(sections, canDrag, button):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections, id: \.id) { section in
                        SectionView(section: section, canDrag: canDrag, server: server, close: close)
                    }
                    if let button {
                        PageButtonView(button: button, isBusy: false, fills: false) {
                            server.view.press(button: button.id)
                        }
                        .padding([.horizontal, .top], Gap.s)
                    }
                }
                .padding(.bottom, Gap.m)
            }
        }
    }
}

private struct SectionView: View {
    let section: SidebarSection
    let canDrag: Bool
    let server: ServerModel
    let close: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: 0) {
            Text(section.title).type(.heading).foregroundStyle(colors.muted).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Gap.s)
            if let button = section.button {
                SymbolButton(button, size: 13, room: 28) { server.view.press(button: button.id) }
            } else if !section.menu.isEmpty {
                MoreMenu(label: "Category options", items: section.menu) {
                    server.view.pick(about: section.id, item: $0)
                }
            }
        }
        .frame(minHeight: 28)
        .padding(EdgeInsets(top: Gap.s, leading: Gap.l, bottom: 2, trailing: Gap.s))
        .takesChannels(canDrag && section.takesChannels) { server.view.moveChannel(id: $0, section: section.id, before: nil) }
        ForEach(section.channels, id: \.id) { channel in
            ChannelRow(channel: channel, canDrag: canDrag && section.takesChannels, server: server) {
                server.view.openChannel(id: channel.id)
                close()
            }
            .takesChannels(canDrag && section.takesChannels) {
                if $0 != channel.id { server.view.moveChannel(id: $0, section: section.id, before: channel.id) }
            }
            ForEach(channel.callers, id: \.id) { caller in
                CallerRow(caller: caller, server: server)
                    // Another one in each channel, and in each category that the channel is in: the lazy stack otherwise moves
                    // the row of somebody who changes channels as it was drawn last, with the marks that they had there.
                    .id("\(section.id)/\(channel.id)/\(caller.id)")
            }
        }
    }
}

private struct ChannelRow: View {
    let channel: SidebarChannel
    let canDrag: Bool
    let server: ServerModel
    let open: () -> Void
    @Environment(\.colors) private var colors
    @State private var isUnderPointer = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.control)
        Button(action: open) {
            HStack(spacing: Gap.s) {
                Image(systemName: channel.icon.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(channel.selected ? colors.accent : colors.muted)
                    .frame(width: 18)
                Text(channel.title)
                    .type(channel.selected || channel.unread ? .titleSmall : .label)
                    .foregroundStyle(channel.selected || channel.unread ? colors.ink : colors.muted)
                    .opacity(channel.muted && !channel.selected ? 0.6 : 1)
                    .lineLimit(1)
                Spacer(minLength: 28)
                // Under the button that comes with the pointer.
                Group {
                    if channel.muted {
                        Image(systemName: PageIcon.mute.symbol).font(.system(size: 11)).foregroundStyle(colors.muted)
                    }
                    if channel.unread { UnreadMark().padding(.trailing, Gap.xs) }
                }
                .opacity(isUnderPointer ? 0 : 1)
            }
            .padding(.horizontal, Gap.s)
            .frame(minHeight: rowHeight)
            .background(channel.selected ? colors.chat : colors.ink.opacity(isUnderPointer ? 0.05 : 0), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(channel.selected ? .isSelected : [])
        .accessibilityValue(state(unread: channel.unread, muted: channel.muted))
        .contextMenu { menu }
        #if os(macOS)
        .overlay(alignment: .trailing) {
            if isUnderPointer, !channel.menu.isEmpty {
                MoreMenu(label: "Channel options", items: channel.menu, pick: pick).padding(.trailing, Gap.xs)
            }
        }
        #endif
        .onHover { isUnderPointer = $0 }
        .padding(.horizontal, Gap.s)
        .padding(.vertical, 1)
        .draggable(canDrag ? channel.id : nil)
    }

    private var rowHeight: CGFloat {
        #if os(macOS)
        34
        #else
        44
        #endif
    }

    @ViewBuilder private var menu: some View { MenuItems(items: channel.menu, pick: pick) }

    private func pick(_ item: String) { server.view.pick(about: channel.id, item: item) }
}

private struct MoreMenu: View {
    let label: String
    let items: [MenuItem]
    let pick: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Menu {
            MenuItems(items: items, pick: pick)
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(colors.muted).frame(width: 28, height: 28).contentShape(.rect)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The person's name on the server with the way to the settings, and below it the buttons that they have there.
private struct PersonPanel: View {
    #if os(macOS)
    private let toolRoom: CGFloat = 32
    #else
    private let toolRoom: CGFloat = 38
    #endif
    let person: Person
    let openProfile: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: Gap.xs) {
            name
            let tools = app.bars.value.person
            if !tools.isEmpty {
                // In the middle of the pane, and closer together where there is not room for all.
                HStack(spacing: 0) {
                    ForEach(tools, id: \.id) {
                        ToolButton(tool: $0, room: toolRoom).frame(minWidth: 0, maxWidth: CGFloat(buttonRoom()))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Gap.s)
            }
        }
        .padding(.vertical, Gap.s)
    }

    private var name: some View {
        HStack(spacing: Gap.s) {
            Button(action: openProfile) { PresentAvatar(avatar: person.avatar, isOnline: true) }
                .buttonStyle(.plain)
                .help("Your profile")
                .accessibilityLabel("Your profile")
            Text(person.name).type(.titleSmall).lineLimit(1)
            Spacer(minLength: 0)
            if let settings = person.settings { ToolButton(tool: settings, room: toolRoom) }
        }
        .padding(.leading, Gap.l)
        .padding(.trailing, Gap.s)
    }
}

// MARK: Dragging channels

/// Before the id of a channel, so that no other text is taken for one.
private let dragged = "raindrop-channel:"

private extension View {
    @ViewBuilder func draggable(_ channel: String?) -> some View {
        if let channel { draggable(dragged + channel) } else { self }
    }

    func takesChannels(_ takes: Bool, put: @escaping (String) -> Void) -> some View {
        modifier(ChannelTarget(takes: takes, put: put))
    }
}

/// A line over what a channel would go before.
private struct ChannelTarget: ViewModifier {
    let takes: Bool
    let put: (String) -> Void
    @State private var isOver = false
    @Environment(\.colors) private var colors

    func body(content: Content) -> some View {
        if takes {
            content
                .overlay(alignment: .top) { Rectangle().fill(colors.accent).frame(height: 2).opacity(isOver ? 1 : 0) }
                .dropDestination(for: String.self) { texts, _ in
                    guard let text = texts.first, text.hasPrefix(dragged) else { return false }
                    put(String(text.dropFirst(dragged.count)))
                    return true
                } isTargeted: { isOver = $0 }
        } else {
            content
        }
    }
}
