import SwiftUI

@main
enum Start {
    static func main() {
        #if DEBUG
        // The tests put the app into a window of their own.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return TestHost.main() }
        #endif
        RaindropApp.main()
    }
}

#if DEBUG
private struct TestHost: SwiftUI.App {
    var body: some Scene { WindowGroup {} }
}
#endif

private struct RaindropApp: SwiftUI.App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var shell: MacShell
    #else
    @UIApplicationDelegateAdaptor private var pushes: PushDelegate
    @State private var outside: OutsideModel?
    #endif
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        #if os(macOS)
        // One window: there is one conversation to be in.
        SwiftUI.Window("Raindrop", id: Self.window) { content }
            .defaultSize(width: 1100, height: 720)
            .windowToolbarStyle(.unifiedCompact)
        MenuBarExtra(isInserted: Bindable(shell).isInMenuBar) {
            MenuBarMenu(shell: shell)
        } label: {
            MenuBarLabel(shell: shell)
        }
        #else
        WindowGroup { content }
        #endif
    }

    #if os(macOS)
    private static let window = "main"
    @Environment(\.openWindow) private var openWindow
    #endif

    private var content: some View {
        WindowView()
            .environment(app)
            .onOpenURL { url in
                // A tap on the Live Activity.
                guard url.scheme == "raindrop", url.host() == "call" else { return }
                #if os(macOS)
                shell.openCall()
                #else
                app.client.openCall()
                #endif
            }
            #if os(macOS)
            .onAppear {
                let open = openWindow
                shell.start(app.client) { open(id: Self.window) }
                Notifications.shared.bringBack = shell.bringBack
            }
            #else
            .onAppear { if outside == nil { outside = OutsideModel(app.client) } }
            .onChange(of: phase, initial: true) {
                app.client.setInFront(inFront: phase == .active)
                app.client.setInBackground(inBackground: phase == .background)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                app.client.leaveCall()
                CallActivity.endAll()
            }
            #endif
    }
}
