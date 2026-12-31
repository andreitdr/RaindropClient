import SwiftUI

/// Everything there is: the stage, the pages over it, and the dialogs over those.
struct WindowView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let colors = Colors(paint: app.paint)
        NavigationStack(path: path) {
            stage
                .navigationDestination(for: UInt64.self) { id in
                    if let page = app.pages.first(where: { $0.id == id }) { OpenPage(screen: page) }
                }
                #if os(iOS)
                .toolbar(.hidden, for: .navigationBar)
                #endif
        }
        .overlay { if let share = app.fullShare { FullShareView(share: share, close: app.client.closeFullShare) } }
        .showsPicture(app.viewer, close: app.client.closeViewer)
        .dialogs(app.dialogs[...])
        .overlay(alignment: .bottom) { NoticeView() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { app.client.setWidth(width: Float($0)) }
        .environment(\.colors, colors)
        .tint(colors.accent)
        .preferredColorScheme(app.paint.dark ? .dark : .light)
        #if os(macOS)
        .toolbarBackground(colors.sidebar, for: .windowToolbar)
        .frame(minWidth: 400, minHeight: 480)
        .background(colors.sidebar)
        #endif
    }

    @ViewBuilder private var stage: some View {
        switch app.stage {
        case .starting: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .cover(screen):
            let screen = app.model(screen)
            PageView(screen: screen).id(screen.id)
        case .home: HomeView()
        }
    }

    /// The system's own ways back put pages away.
    private var path: Binding<[UInt64]> {
        Binding { app.pages.map(\.id) } set: { left in
            for page in app.pages where !left.contains(page.id) { app.close(page) }
        }
    }
}

private struct OpenPage: View {
    let screen: ScreenModel
    @Environment(\.colors) private var colors

    var body: some View {
        page
            .navigationTitle(screen.page.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(screen.page.title).place(.title).foregroundStyle(colors.ink).accessibilityAddTraits(.isHeader)
                }
            }
            .toolbarBackground(colors.sidebar, for: .navigationBar)
            #endif
    }

    @ViewBuilder private var page: some View {
        switch screen.page.look {
        case .settings: SettingsView(screen: screen)
        case .layout:
            if case let .layout(draft, rules) = screen.page.sections.first?.rows.first {
                LayoutEditor(screen: screen, draft: draft, rules: rules)
            }
        default: PageView(screen: screen)
        }
    }
}

/// A few words at the foot of the window that go by themselves.
private struct NoticeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        ZStack {
            if let notice = app.notice {
                Text(notice.text)
                    .type(.body)
                    .foregroundStyle(colors.onInk)
                    .padding(.horizontal, Gap.l)
                    .padding(.vertical, Gap.m)
                    .background(colors.ink, in: .rect(cornerRadius: Corner.control))
                    .frame(maxWidth: 480)
                    .padding(Gap.l)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: notice.id) {
                        AccessibilityNotification.Announcement(notice.text).post()
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { app.client.noticeSeen(id: notice.id) }
                    }
            }
        }
        .animation(.settle, value: app.notice?.id)
    }
}
