import SwiftUI

/// What the window shows, as SwiftUI follows it. Everything in it comes from the core.
@MainActor @Observable
final class AppModel {
    let client: Client
    private let window: Watched<WindowState>
    let home: Watched<Home>
    /// The person has put these away, and the core has not heard of it yet.
    private var closing: Set<UInt64> = []
    @ObservationIgnored private var models: [UInt64: ScreenModel] = [:]
    @ObservationIgnored private var appearance: SystemAppearance?

    convenience init() { self.init(platform: ApplePlatform(), host: ApplePlatform.host) }

    init(platform: any Platform, host: Host) {
        let client = Client.start(platform: platform, host: host)
        self.client = client
        window = Watched(client.window, subscribe: client.subscribe)
        home = Watched(client.home, subscribe: client.subscribeHome)
        appearance = SystemAppearance { client.setSystemDark(dark: $0) }
    }

    var stage: Stage { window.value.stage }
    var notice: Notice? { window.value.notice }
    var paint: Paint { window.value.paint }
    var pages: [ScreenModel] { open(window.value.pages) }
    var dialogs: [ScreenModel] { open(window.value.dialogs) }

    /// The same model for as long as a screen is open, whatever it is read from.
    func model(_ screen: Screen) -> ScreenModel {
        let id = screen.id()
        if let known = models[id] { return known }
        let model = ScreenModel(screen, id: id)
        models[id] = model
        return model
    }

    func close(_ screen: ScreenModel) {
        guard !screen.page.stays else { return }
        closing.insert(screen.id)
        screen.screen.putAway()
    }

    private func open(_ screens: [Screen]) -> [ScreenModel] {
        screens.map(model).filter { !closing.contains($0.id) }
    }
}

/// One open page or dialog.
@MainActor @Observable
final class ScreenModel: Identifiable {
    let id: UInt64
    let screen: Screen
    private let watched: Watched<Page>

    init(_ screen: Screen, id: UInt64) {
        self.id = id
        self.screen = screen
        watched = Watched(screen.page, subscribe: screen.subscribe)
    }

    var page: Page { watched.value }

    /// What the return key does.
    var main: PageButton? { page.actions.first { $0.style == .main } }

    func press(_ id: String) { screen.press(id: id) }
}
