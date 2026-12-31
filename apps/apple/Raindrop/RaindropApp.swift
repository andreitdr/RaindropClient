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
    #if os(iOS)
    @UIApplicationDelegateAdaptor private var pushes: PushDelegate
    #endif
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        #if os(macOS)
        // One window: there is one conversation to be in.
        SwiftUI.Window("Raindrop", id: "main") { content }
            .defaultSize(width: 1100, height: 720)
            .windowToolbarStyle(.unifiedCompact)
        #else
        WindowGroup { content }
        #endif
    }

    private var content: some View {
        WindowView()
            .environment(app)
            #if os(macOS)
            .onReceive(front(NSApplication.didBecomeActiveNotification)) { _ in app.client.setInFront(inFront: true) }
            .onReceive(front(NSApplication.didResignActiveNotification)) { _ in app.client.setInFront(inFront: false) }
            .onReceive(front(NSApplication.willTerminateNotification)) { _ in app.client.leaveCall() }
            #else
            .onChange(of: phase, initial: true) {
                app.client.setInFront(inFront: phase == .active)
                app.client.setInBackground(inBackground: phase == .background)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                app.client.leaveCall()
            }
            #endif
    }

    #if os(macOS)
    private func front(_ name: Notification.Name) -> NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: name)
    }
    #endif
}
