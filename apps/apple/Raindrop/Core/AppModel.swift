import SwiftUI

/// What the window shows, as SwiftUI follows it. Everything in it comes from the core.
@MainActor @Observable
final class AppModel {
    let client: Client
    private let window: Watched<WindowState>
    let home: Watched<Home>
    let bars: Watched<Bars>
    private let speaking: Watched<Speaking>
    /// The person has put these away, and the core has not heard of it yet.
    private var closing: Set<UInt64> = []
    @ObservationIgnored private var models: [UInt64: ScreenModel] = [:]
    @ObservationIgnored private var server: ServerModel?
    @ObservationIgnored private var appearance: SystemAppearance?

    /// The members' pictures, by what the core calls them. Another one has another name.
    @ObservationIgnored private let pictures = NSCache<NSString, CGImage>()

    convenience init() {
        self.init(platform: ApplePlatform(), calls: AppleCalls(), host: ApplePlatform.host)
        let client = client
        Notifications.shared.start { client.openNotification(server: $0.server, channel: $0.channel, message: $0.message) }
        #if os(iOS)
        PushDelegate.changed = { client.pushTokenChanged() }
        #endif
    }

    init(platform: any Platform, calls: any CallSystem, host: Host) {
        let client = Client.start(platform: platform, calls: calls, host: host)
        self.client = client
        window = Watched(client.window, subscribe: client.subscribe)
        home = Watched(client.home, subscribe: client.subscribeHome)
        bars = Watched(client.bars, subscribe: client.subscribeBars)
        speaking = Watched(client.speaking, subscribe: client.subscribeSpeaking)
        appearance = SystemAppearance { client.setSystemDark(dark: $0) }
    }

    var stage: Stage { window.value.stage }
    var notice: Notice? { window.value.notice }
    var paint: Paint { window.value.paint }
    var viewer: Viewer? { window.value.viewer }
    var fullShare: FullShare? { window.value.fullShare }
    var layout: HomeLayout { home.value.layout }
    var pages: [ScreenModel] { open(window.value.pages) }
    var dialogs: [ScreenModel] { open(window.value.dialogs) }

    /// Whether they are heard in the call right now.
    func speaks(_ member: String) -> Bool { speaking.value.members.contains(member) }

    func picture(_ id: String) -> CGImage? {
        if let known = pictures.object(forKey: id as NSString) { return known }
        guard let picture = client.picture(id: id).flatMap(CGImage.from) else { return nil }
        pictures.setObject(picture, forKey: id as NSString)
        return picture
    }

    /// The same model for as long as a screen is open, whatever it is read from.
    func model(_ screen: Screen) -> ScreenModel {
        let id = screen.id()
        if let known = models[id] { return known }
        let model = ScreenModel(screen, id: id)
        models[id] = model
        return model
    }

    /// The same model for as long as the server is open.
    func model(_ view: ServerView) -> ServerModel {
        let id = view.id()
        if let server, server.id == id { return server }
        let model = ServerModel(view, id: id)
        server = model
        return model
    }

    func close(_ screen: ScreenModel) {
        // One that stays may still ask whether to go.
        if !screen.page.stays { closing.insert(screen.id) }
        screen.screen.putAway()
    }

    private func open(_ screens: [Screen]) -> [ScreenModel] {
        screens.map(model).filter { !closing.contains($0.id) }
    }
}

/// The server that is open.
@MainActor @Observable
final class ServerModel: Identifiable {
    let id: UInt64
    let view: ServerView
    let sidebar: Watched<Sidebar>
    let main: Watched<MainPane>
    let members: Watched<MemberList>
    @ObservationIgnored private var chat: ChatModel?
    @ObservationIgnored private var voice: VoiceModel?

    init(_ view: ServerView, id: UInt64) {
        self.id = id
        self.view = view
        sidebar = Watched(view.sidebar, subscribe: view.subscribeSidebar)
        main = Watched(view.main, subscribe: view.subscribeMain)
        members = Watched(view.members, subscribe: view.subscribeMembers)
    }

    /// The same model for as long as the conversation is open.
    func model(_ view: ChatView) -> ChatModel {
        let id = view.id()
        if let chat, chat.id == id { return chat }
        let model = ChatModel(view, id: id)
        chat = model
        return model
    }

    /// The same model for as long as the voice channel is open.
    func model(_ view: VoiceView) -> VoiceModel {
        let id = view.id()
        if let voice, voice.id == id { return voice }
        let model = VoiceModel(view, id: id)
        voice = model
        return model
    }
}

/// The voice channel that is open.
@MainActor @Observable
final class VoiceModel: Identifiable {
    let id: UInt64
    let view: VoiceView
    let state: Watched<VoiceState>

    init(_ view: VoiceView, id: UInt64) {
        self.id = id
        self.view = view
        state = Watched(view.state, subscribe: view.subscribe)
    }

    func press(_ id: String) { view.press(id: id) }

    /// In steps of a twentieth.
    func setVolume(of member: String, to volume: Double) {
        view.setShareVolume(member: member, volume: (volume * 20).rounded() / 20)
    }
}

/// The conversation that is open.
@MainActor @Observable
final class ChatModel: Identifiable {
    let id: UInt64
    let chat: ChatView
    let state: Watched<ChatState>
    let rows: Watched<ChatRows>
    let composer: Watched<Composer>
    let focus: Watched<UInt64>
    let files: FileShelf

    init(_ chat: ChatView, id: UInt64) {
        self.id = id
        self.chat = chat
        files = chat.files()
        state = Watched(chat.state, subscribe: chat.subscribeState)
        rows = Watched(chat.rows, subscribe: chat.subscribeRows)
        composer = Watched(chat.composer, subscribe: chat.subscribeComposer)
        focus = Watched(chat.focus, subscribe: chat.subscribeFocus)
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

    func slide(_ slider: PageSlider, to value: Double) {
        let value = (value / slider.step).rounded() * slider.step
        if value != slider.value { screen.slide(id: slider.id, value: value) }
    }
}
