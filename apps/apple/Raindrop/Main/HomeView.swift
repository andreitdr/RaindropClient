import SwiftUI

/// The rail of servers, and the one that is open.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity).background(colors.rail)
    }

    @ViewBuilder private var content: some View {
        switch app.home.value.content {
        case .waiting:
            Panes(server: nil) { ProgressView() }
        case let .pane(screen):
            let screen = app.model(screen)
            Panes(server: nil) { PageView(screen: screen).id(screen.id) }
        case let .server(view):
            let server = app.model(view)
            if app.layout.isNarrow {
                NarrowServer(server: server)
            } else {
                Panes(server: server) { MainPaneView(server: server, openMenu: nil) }
            }
        }
    }
}

/// What there is beside each other. Without a server there are neither channels nor members.
private struct Panes<Content: View>: View {
    let server: ServerModel?
    @ViewBuilder let content: Content
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        let panes = app.layout.panes
        HStack(spacing: 0) {
            // The rail stays where there is no room for anything else beside the content.
            if server == nil, !panes.contains(where: { $0.kind == .servers }) { ServerRail().frame(width: 76) }
            ForEach(panes, id: \.kind) { pane in
                switch pane.kind {
                case .servers: ServerRail().frame(width: width(pane))
                case .channels: if let server { SidebarView(server: server) {}.frame(width: width(pane)) }
                case .members: if let server { MembersView(server: server).frame(width: width(pane)) }
                case .content: content.onSheet()
                }
            }
        }
    }

    private func width(_ pane: HomePane) -> CGFloat? { pane.width.map { CGFloat($0) } }
}

private extension View {
    /// The rounded sheet that the conversation is on.
    func onSheet() -> some View { modifier(Sheet()) }
}

private struct Sheet: ViewModifier {
    @Environment(\.colors) private var colors

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.chat)
            .clipShape(.rect(cornerRadius: Corner.sheet))
            .padding([.vertical, .trailing], Gap.s)
    }
}

/// One of a server's panes by itself.
struct PaneContent: View {
    let kind: PaneKind
    let server: ServerModel

    var body: some View {
        switch kind {
        case .servers: ServerRail()
        case .channels: SidebarView(server: server) {}
        case .content: MainPaneView(server: server, openMenu: nil).onSheet()
        case .members: MembersView(server: server)
        }
    }
}

/// Only the conversation. The lists are pulled out from the left, and the members from the right.
private struct NarrowServer: View {
    let server: ServerModel
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    @State private var width: CGFloat = 0
    @State private var hasListsOut = false
    /// The core knows this too, as one of its buttons shows them.
    @State private var hasMembersOut = false

    var body: some View {
        VStack(spacing: 0) {
            // There is no other place for it here.
            if let call = app.bars.value.call { CallBarView(bar: call, tools: app.bars.value.narrow) }
            MainPaneView(server: server) { withAnimation(.settle) { hasListsOut = true } }
        }
            .frame(maxWidth: .infinity)
            .background(colors.chat)
            .drawer(.leading, width: min(76 + 300, width - 56), isOut: $hasListsOut) {
                HStack(spacing: 0) {
                    ServerRail().frame(width: 76)
                    SidebarView(server: server) { withAnimation(.settle) { hasListsOut = false } }
                }
            }
            .drawer(.trailing, width: min(320, width * 0.85), isOut: $hasMembersOut, canPull: app.layout.canHaveMembersOut) {
                MembersView(server: server)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: app.layout.hasMembersOut, initial: true) { _, isOut in
                withAnimation(.settle) { hasMembersOut = isOut }
            }
            .onChange(of: hasMembersOut) { app.client.showMembers(wanted: hasMembersOut) }
    }
}

private extension View {
    /// Something that is pulled out over this from the `edge`, and pushed back from anywhere.
    func drawer(
        _ edge: HorizontalEdge, width: CGFloat, isOut: Binding<Bool>, canPull: Bool = true,
        @ViewBuilder drawn: () -> some View
    ) -> some View {
        modifier(Drawer(edge: edge, width: max(0, width), isOut: isOut, canPull: canPull, drawn: drawn()))
    }
}

private struct Drawer<Drawn: View>: ViewModifier {
    let edge: HorizontalEdge
    let width: CGFloat
    @Binding var isOut: Bool
    let canPull: Bool
    let drawn: Drawn
    /// Goes back to nothing when the finger lifts, and moves as `isOut` does then: at once, what was pulled out would jump
    /// back before it settles.
    @GestureState(resetTransaction: Transaction(animation: .settle)) private var dragged: CGFloat = 0
    @Environment(\.colors) private var colors

    /// Which way it comes out.
    private var way: CGFloat { edge == .leading ? 1 : -1 }
    private var side: Alignment { edge == .leading ? .leading : .trailing }

    func body(content: Content) -> some View {
        let shown = min(width, max(0, (isOut ? width : 0) + dragged * way))
        content
            .overlay {
                Color.black.opacity(0.45 * (width > 0 ? shown / width : 0))
                    .ignoresSafeArea()
                    .allowsHitTesting(isOut)
                    .onTapGesture { withAnimation(.settle) { isOut = false } }
                    .accessibilityHidden(true)
            }
            .overlay(alignment: side) {
                drawn
                    .frame(width: width)
                    .background(colors.sidebar)
                    .offset(x: (shown - width) * way)
                    .accessibilityHidden(!isOut)
            }
            .overlay(alignment: side) {
                // Below the head, whose buttons are there too.
                if !isOut, canPull { Color.clear.frame(width: 20).contentShape(.rect).gesture(pull).padding(.top, 52) }
            }
            .gesture(pull, isEnabled: isOut)
            #if os(iOS)
            // The keyboard belongs to the conversation, and would cover half of what comes out.
            .onChange(of: shown > 0) { _, isSeen in
                guard isSeen else { return }
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            #endif
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragged) { drag, dragged, _ in dragged = drag.translation.width }
            .onEnded { drag in
                let end = (isOut ? width : 0) + drag.predictedEndTranslation.width * way
                withAnimation(.settle) { isOut = end > width / 2 }
            }
    }
}

/// The channel that is open, or why there is none.
private struct MainPaneView: View {
    let server: ServerModel
    let openMenu: (() -> Void)?
    @Environment(\.colors) private var colors

    var body: some View {
        switch server.main.value {
        case .waiting:
            empty { ProgressView() }
        case let .nothing(text):
            empty {
                Text(text).type(.body).foregroundStyle(colors.muted).multilineTextAlignment(.center).padding(32)
            }
        case let .chat(chat):
            let chat = server.model(chat)
            ConversationView(chat: chat, openMenu: openMenu).id(chat.id)
        case let .voice(voice):
            let voice = server.model(voice)
            VoicePane(voice: voice, openMenu: openMenu).id(voice.id)
        }
    }

    private func empty(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let openMenu { MenuButton(press: openMenu) }
                Spacer(minLength: 0)
                HeadTools()
            }
            .frame(minHeight: 52)
            .padding(.trailing, Gap.xs)
            Hairline()
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Opens the lists where there is no room for them.
struct MenuButton: View {
    let press: () -> Void

    var body: some View { SymbolButton(symbol: "line.3.horizontal", label: "Servers and channels", press: press) }
}

struct Hairline: View {
    @Environment(\.colors) private var colors

    var body: some View { Rectangle().fill(colors.hairline).frame(height: 1) }
}

struct ServerRail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: Gap.m) {
            ScrollView {
                VStack(spacing: Gap.m) {
                    ForEach(app.home.value.rail, id: \.id) { ServerDrop(server: $0) }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            ForEach(app.bars.value.rail, id: \.id) { tool in
                ToolButton(tool: tool, size: 18, room: 48)
                    .environment(\.symbolInk, colors.accent)
                    .background(colors.raised, in: .circle)
            }
        }
        .padding(.vertical, Gap.m)
        .frame(maxWidth: .infinity)
        .background(colors.rail)
    }
}

/// A circle for a server, drawn up into the app's drop while it is the one that is open.
private struct ServerDrop: View {
    let server: RailServer
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        let amount: CGFloat = server.selected ? 1 : 0
        Button { app.client.selectServer(id: server.id) } label: {
            Text(server.initial)
                .place(.title)
                .foregroundStyle(server.selected ? colors.onAccent : colors.ink)
                // A drop is heavier at the bottom, so its letter sits lower than a circle's.
                .offset(y: 5 * amount)
                .frame(width: 48, height: 48)
                .background { DropShape(amount: amount).fill(server.selected ? colors.accent : colors.raised) }
                .contentShape(DropShape(amount: amount))
                // The drop stands a little taller than its place, and the menu lifts all of it.
                .padding(Gap.xs)
                .liftedWhole()
                .padding(-Gap.xs)
        }
        .buttonStyle(.plain)
        .animation(isCalm ? nil : .settle, value: server.selected)
        .overlay(alignment: .bottomTrailing) {
            // Apart from the circle that it is on the edge of.
            Group {
                if server.unread {
                    UnreadMark()
                } else if server.muted {
                    Image(systemName: PageIcon.mute.symbol).font(.system(size: 10)).foregroundStyle(colors.muted)
                }
            }
            .padding(2)
            .background(colors.rail, in: .circle)
        }
        .help(server.name)
        .accessibilityLabel(server.name)
        .accessibilityValue(state(unread: server.unread, muted: server.muted))
        .accessibilityAddTraits(server.selected ? .isSelected : [])
        .contextMenu {
            MenuItems(items: server.menu) { app.client.pickFromServerMenu(server: server.id, item: $0) }
        }
    }
}

/// For those who hear what the marks say.
func state(unread: Bool, muted: Bool) -> String {
    [unread ? "unread" : nil, muted ? "muted" : nil].compactMap(\.self).joined(separator: ", ")
}

private extension View {
    /// A phone lifts what a menu is about off the page. A Mac does not.
    func liftedWhole() -> some View {
        #if os(iOS)
        contentShape(.contextMenuPreview, .circle)
        #else
        self
        #endif
    }
}
