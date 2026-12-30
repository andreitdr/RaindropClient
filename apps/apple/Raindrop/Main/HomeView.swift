import SwiftUI

/// The rail of servers, and the one that is open.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    @State private var width: CGFloat = 0

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.rail)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder private var content: some View {
        switch app.home.value.content {
        case .waiting:
            BesideTheRail { ProgressView() }
        case let .pane(screen):
            let screen = app.model(screen)
            BesideTheRail { PageView(screen: screen).id(screen.id) }
        case let .server(view):
            let server = app.model(view)
            // Under this width the lists are in a drawer over the conversation.
            if width >= 680 { WideServer(server: server) } else { NarrowServer(server: server, width: width) }
        }
    }
}

/// The rail, and what is there instead of a server's channels.
private struct BesideTheRail<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            ServerRail()
            Sheet { content }
        }
    }
}

/// The rounded sheet that the conversation is on.
private struct Sheet<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colors) private var colors

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.chat)
            .clipShape(.rect(cornerRadius: Corner.sheet))
            .padding([.vertical, .trailing], Gap.s)
    }
}

private struct WideServer: View {
    let server: ServerModel

    var body: some View {
        HStack(spacing: 0) {
            ServerRail()
            SidebarView(server: server) {}.frame(width: 300)
            Sheet { MainPaneView(server: server, openMenu: nil) }
        }
    }
}

private struct NarrowServer: View {
    let server: ServerModel
    let width: CGFloat
    @State private var isOpen = false
    @GestureState private var dragged: CGFloat = 0
    @Environment(\.colors) private var colors

    var body: some View {
        let length = max(0, min(76 + 300, width - 56))
        let shown = min(length, max(0, (isOpen ? length : 0) + dragged))
        MainPaneView(server: server) { withAnimation(.settle) { isOpen = true } }
            .background(colors.chat)
            .overlay {
                Color.black.opacity(0.45 * (length > 0 ? shown / length : 0))
                    .ignoresSafeArea()
                    .allowsHitTesting(isOpen)
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .leading) {
                HStack(spacing: 0) {
                    ServerRail()
                    SidebarView(server: server, close: close)
                }
                .frame(width: length)
                .background(colors.sidebar)
                .offset(x: shown - length)
                .accessibilityHidden(!isOpen)
            }
            // Pulled out from the edge, and pushed back from anywhere.
            .overlay(alignment: .leading) {
                if !isOpen { Color.clear.frame(width: 20).contentShape(.rect).gesture(pull(length)) }
            }
            .gesture(pull(length), isEnabled: isOpen)
            #if os(iOS)
            // The keyboard belongs to the conversation, and would cover half of the lists.
            .onChange(of: shown > 0) { _, isSeen in
                guard isSeen else { return }
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            #endif
    }

    private func close() { withAnimation(.settle) { isOpen = false } }

    private func pull(_ length: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($dragged) { drag, dragged, _ in dragged = drag.translation.width }
            .onEnded { drag in
                let end = (isOpen ? length : 0) + drag.predictedEndTranslation.width
                withAnimation(.settle) { isOpen = end > length / 2 }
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
        }
    }

    private func empty(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack { if let openMenu { MenuButton(press: openMenu) } }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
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

private struct ServerRail: View {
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
            Button { app.client.addServer() } label: {
                Image(systemName: PageIcon.add.symbol)
                    .imageScale(.large)
                    .frame(width: 48, height: 48)
                    .background(colors.raised, in: .circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(colors.accent)
            .help("Add a server")
            .accessibilityLabel("Add a server")
        }
        .padding(.vertical, Gap.m)
        .frame(width: 76)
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
        .help(server.name)
        .accessibilityLabel(server.name)
        .accessibilityAddTraits(server.selected ? .isSelected : [])
        .contextMenu {
            MenuItems(items: app.client.serverMenu()) { app.client.pickFromServerMenu(server: server.id, item: $0) }
        }
    }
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
