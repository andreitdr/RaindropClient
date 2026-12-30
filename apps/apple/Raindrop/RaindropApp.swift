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
            .onChange(of: phase) {
                if phase == .active { app.client.cameToFront() }
            }
    }
}
