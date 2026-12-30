import SwiftUI

/// The rail of servers, and the one that is open.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: 0) {
            ServerRail(servers: app.home.value.rail)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(colors.chat)
                .clipShape(.rect(cornerRadius: Corner.sheet))
                .padding([.vertical, .trailing], Gap.s)
        }
        .background(colors.rail)
    }

    @ViewBuilder private var content: some View {
        switch app.home.value.content {
        case .waiting: ProgressView()
        case let .pane(screen):
            let screen = app.model(screen)
            PageView(screen: screen).id(screen.id)
        case .server: Color.clear
        }
    }
}

private struct ServerRail: View {
    let servers: [RailServer]
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: Gap.m) {
            ScrollView {
                VStack(spacing: Gap.m) {
                    ForEach(servers, id: \.id) { ServerDrop(server: $0) }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
            RailButton(icon: .settings, label: "User settings") { app.client.openSettings() }
            RailButton(icon: .add, label: "Add a server") { app.client.addServer() }
        }
        .padding(.vertical, Gap.m)
        .frame(width: 76)
        .background(colors.rail)
    }
}

private struct RailButton: View {
    let icon: PageIcon
    let label: String
    let press: () -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        Button(action: press) {
            Image(systemName: icon.symbol)
                .imageScale(.large)
                .frame(width: 48, height: 48)
                .background(colors.raised, in: .circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(colors.accent)
        .help(label)
        .accessibilityLabel(label)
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
