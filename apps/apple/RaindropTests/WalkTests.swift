import SwiftUI
import XCTest
#if os(iOS)
@testable import Raindrop
#endif

/// Uses the app as a person would, with the system it asks things of kept in memory. The server to join is named by
/// `RAINDROP_TEST_SERVER` (`cargo run -p raindrop_company` prints one, with Bob on it), and pictures of each step go to
/// the folder that `RAINDROP_PICTURES` names. Without the first, nothing is tried.
@MainActor
final class WalkTests: XCTestCase {
    func testANewPersonJoinsAServerAndLooksAtTheSettings() async throws {
        guard let address = ProcessInfo.processInfo.environment["RAINDROP_TEST_SERVER"] else {
            throw XCTSkip("RAINDROP_TEST_SERVER names no server")
        }
        let parts = address.split(separator: ":").map(String.init)
        let walk = try Walk()
        try await walk.picture("welcome")
        try await walk.press("I'm new to Raindrop")
        try await walk.sees("Save your recovery words")
        try await walk.picture("words")
        let words = walk.words
        try await walk.press("I wrote them down")
        let asked = try await walk.page { !$0.fields.isEmpty }
        for field in asked.page().fields {
            let number = try XCTUnwrap(Int(field.label.dropFirst("Word ".count)))
            asked.write(id: field.id, text: words[number - 1])
        }
        try await walk.press("Done")
        #if os(iOS)
        try await walk.sees("Also back up to iCloud Keychain?")
        try await walk.picture("cloud")
        try await walk.press("Cancel")
        #endif
        try await walk.write("PIN", "246810")
        try await walk.write("PIN again", "246810")
        try await walk.press("Set PIN")
        try await walk.write("Host", parts[0])
        try await walk.write("Port", parts[1])
        try await walk.write("Nickname (optional)", "Home")
        try await walk.picture("address")
        try await walk.press("Connect")
        try await walk.write("Username", "ada\(Int.random(in: 1000 ... 9999))")
        try await walk.press("Join")
        try await walk.waits("the server") { walk.app.home.value.rail.first?.selected == true }
        try await talk(walk)

        walk.app.client.openSettings()
        try await walk.press("Dark")
        try await walk.picture("dark")
        try await walk.press("Match system")
        try await walk.press("Identity & devices")
        try await walk.sees("This is your only device.")
        try await walk.picture("identity")
        if let code = ProcessInfo.processInfo.environment["RAINDROP_TEST_PAIRING"] { try await pair(walk, code) }
        try await walk.press("Authenticator")
        try await walk.write("PIN", "246810")
        try await walk.press("Confirm")
        try await walk.sees("Scan this with an authenticator app")
        try await walk.picture("authenticator")
        try await walk.press("Cancel")
        if ProcessInfo.processInfo.environment["RAINDROP_TEST_PAIRING"] != nil { try await lose(walk) }
        try await walk.press("Replace my identity")
        try await walk.sees("What the stolen device has already read stays on it.")
        try await walk.picture("replace")
        try await walk.goBack()
        if walk.app.pages.last?.page.nav == nil { try await walk.goBack() }
        try await walk.press("Home")
        try await walk.sees("End-to-end encrypted on Home")
        try await walk.picture("server settings")
        try await walk.press("Roles")
        try await walk.sees("Members can do everything any of their roles allows.")
        try await walk.press("everyone")
        try await walk.sees("You can see this role, but changing roles needs the Manage roles permission.")
        try await walk.picture("role")
        try await walk.goBack()
        try await walk.goBack()
        #if os(macOS)
        walk.window.setContentSize(NSSize(width: 480, height: 720))
        try await walk.waits("one column") { walk.app.pages.last?.page.nav == nil }
        try await walk.picture("narrow")
        #endif
    }
}

/// Pairs the device that shows this code: `cargo run -p raindrop_company walk`, which starts over a little later.
@MainActor
private func pair(_ walk: Walk, _ code: String) async throws {
    try await walk.press("Pair a device")
    try await walk.write("Pairing code", code)
    try await walk.press("Continue")
    try await walk.sees("It will be able to sign in to every server you are on")
    try await walk.picture("pair")
    try await walk.press("Pair")
    try await walk.write("PIN", "246810")
    try await walk.press("Confirm")
    try await walk.sees("\"Phone\"")
    try await walk.picture("copying")
    try await walk.sees("now has everything this device has.")
    try await walk.picture("copied")
    try await walk.press("Done")
    try await walk.sees("Connected. Both hold the same")
    try await walk.picture("devices")
    #if os(iOS)
    // Over the network, as only the phone looks for it in a test: a Mac would ask whoever sits at it.
    try await walk.sees("On this network with a new key")
    try await walk.press("Sync…")
    try await walk.sees("Does \"Phone\" show this number as well?")
    try await walk.picture("number")
    try await walk.press("It shows the same")
    try await walk.write("PIN", "246810")
    try await walk.press("Confirm")
    try await walk.sees("Connected. Both hold the same")
    #endif
}

/// Cuts off the device that was paired, but for the new authenticator that ends it.
@MainActor
private func lose(_ walk: Walk) async throws {
    try await walk.press("I lost a device")
    try await walk.sees("Which device did you lose?")
    try await walk.picture("lost")
    try await walk.press("Phone")
    try await walk.write("PIN", "246810")
    try await walk.press("Confirm")
    try await walk.sees("Signed out.")
    try await walk.picture("signed out")
    try await walk.press("Later")
    try await walk.sees("Your lost device can still add itself back.")
    try await walk.picture("still lost")
}

/// Says hello to Bob, who has a lot to say.
@MainActor
private func talk(_ walk: Walk) async throws {
    try await walk.waits("the first message") { walk.message("The kettle is on.") != nil || walk.rows.count == 1 }
    try await walk.picture("server")
    let chat = try XCTUnwrap(walk.chat)
    chat.write(before: "Hello! Is ", after: " there?")
    chat.write(before: "Hello! Is @b", after: " there?")
    try await walk.waits("an offer") { !chat.composer().offers.isEmpty }
    try await walk.picture("mention")
    chat.pickOffer(id: chat.composer().offers[0].id)
    chat.send()
    try await walk.waits("Bob's last words") { walk.message("Say something back whenever you like.") != nil }
    try await walk.picture("conversation")
    #if os(iOS)
    try await walk.dark { try await walk.picture("conversation in the dark") }
    #endif

    try await meet(walk)

    chat.press(button: "search")
    let search = try await walk.page { $0.fields.contains { $0.kind == .search } }
    search.write(id: search.page().fields[0].id, text: "kitch")
    try await walk.waits("what was found") { search.page().rows.contains { if case .found = $0 { true } else { false } } }
    try await walk.picture("search")
    try await walk.press("Close")
    chat.press(button: "pins")
    try await walk.sees("Pinned in #general")
    try await walk.picture("pins")
    try await walk.press("Close")

    let soup = try XCTUnwrap(walk.message("There is soup in the kitchen."))
    chat.act(row: soup.id, action: "edits")
    try await walk.sees("Edit history")
    try await walk.picture("edits")
    try await walk.press("Close")
    chat.act(row: soup.id, action: "report")
    try await walk.sees("Report message?")
    try await walk.picture("report")
    try await walk.press("Cancel")
    chat.write(before: "On second thought…", after: "")
    chat.send()
    try await walk.waits("a message that is sent") { walk.message("On second thought…")?.message.actions.isEmpty == false }
    try chat.act(row: XCTUnwrap(walk.message("On second thought…")).id, action: "delete")
    try await walk.sees("Delete message?")
    try await walk.press("Delete")
    try await walk.waits("it is gone") { walk.rows.contains { $0.message.note?.text == "Message deleted" } }
    let mine = try XCTUnwrap(walk.rows.first { !$0.message.reactions.isEmpty })
    chat.act(row: mine.id, action: "edit")
    try await walk.waits("the edit") { chat.composer().isEditing }
    try await walk.picture("editing")
    chat.cancelAbout()

    let story = try XCTUnwrap(walk.rows.first { $0.message.files.contains { $0.look != .card } })
    chat.files().show(id: story.message.files[0].id)
    try await walk.waits("the picture") { walk.app.viewer != nil }
    try await walk.picture("picture")
    walk.app.client.closeViewer()
    chat.goTo(message: mine.id)
    try await walk.waits("the message") { walk.rows.contains { $0.message.isHighlighted } }
    try await walk.picture("jumped to")
    #if os(macOS)
    try await Task.sleep(for: .seconds(1))
    walk.window.setContentSize(NSSize(width: 480, height: 720))
    try await walk.picture("narrow conversation")
    walk.window.setContentSize(NSSize(width: 1100, height: 720))
    #endif
}

/// The members, Bob's card and the person's own profile.
@MainActor
private func meet(_ walk: Walk) async throws {
    guard case let .server(view) = walk.app.home.value.content else { return XCTFail("no server is open") }
    #if os(iOS)
    walk.app.client.showMembers(wanted: true)
    try await walk.picture("members")
    #endif
    var bob: MemberRow?
    try await walk.waits("Bob") {
        guard case let .members(groups) = view.members() else { return false }
        bob = groups.flatMap(\.members).first { $0.name == "bob" }
        return bob != nil
    }
    try view.openMember(id: XCTUnwrap(bob).id)
    try await walk.sees("Changing roles needs the Manage roles permission.")
    try await walk.picture("member")
    try await walk.press("Close")
    walk.app.client.showMembers(wanted: false)
    view.press(button: "profile")
    try await walk.write("About you", "Likes boats.")
    try await walk.picture("profile")
    try await walk.press("Save")
    try await walk.waits("it is saved") { walk.app.dialogs.isEmpty }
}

/// The app in a window of its own, which on the Mac is never on the screen.
@MainActor
private final class Walk {
    let app: AppModel
    #if os(macOS)
    let window: NSWindow
    #else
    let window: UIWindow
    #endif
    private let folder = FileManager.default.temporaryDirectory.appending(path: "raindrop-\(UUID().uuidString)")
    private let pictures = ProcessInfo.processInfo.environment["RAINDROP_PICTURES"].map { URL(filePath: $0) }
    private var step = 0

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let folder = folder
        func host(_ system: HostSystem, _ name: String) -> Host {
            Host(system: system, name: name, folder: folder.path, cache: folder.appending(path: "cache").path)
        }
        #if os(macOS)
        app = AppModel(platform: TestPlatform(), host: host(.macos, "Laptop"))
        let view = NSHostingView(rootView: WindowView().environment(app))
        window = NSWindow(
            contentRect: NSRect(x: -9000, y: -9000, width: 1100, height: 720),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        // Far beside every screen: sheets are only shown over a window that is.
        window.orderFrontRegardless()
        #else
        app = AppModel(platform: TestPlatform(), host: host(.ios, "Phone"))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = UIWindow(windowScene: try XCTUnwrap(scene))
        window.rootViewController = UIHostingController(rootView: WindowView().environment(app))
        window.makeKeyAndVisible()
        #endif
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// What the person has to answer first.
    private var top: Screen? {
        if let dialog = app.dialogs.last { return dialog.screen }
        if let page = app.pages.last { return page.screen }
        if case let .cover(screen) = app.stage { return screen }
        if case let .pane(screen) = app.home.value.content { return screen }
        return nil
    }

    /// The conversation that is open.
    var chat: ChatView? {
        guard case let .server(view) = app.home.value.content, case let .chat(chat) = view.main() else { return nil }
        return chat
    }

    var rows: [(id: String, message: MessageRow)] {
        guard let chat else { return [] }
        return chat.rows().rows.compactMap {
            if case let .message(message) = chat.row(id: $0.id) { ($0.id, message) } else { nil }
        }
    }

    func message(_ text: String) -> (id: String, message: MessageRow)? {
        rows.last { $0.message.text.map(\.text).joined() == text }
    }

    func dark(_ look: () async throws -> Void) async throws {
        app.client.setSystemDark(dark: true)
        try await look()
        app.client.setSystemDark(dark: false)
    }

    func waits(_ what: String, until isSo: () -> Bool) async throws {
        for _ in 0 ..< 400 {
            if isSo() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        let here = top.map { "\($0.page().title): \($0.page().said)" }
        let chat = chat.map { "\($0.state().body), \(rows.map(\.message))" }
        XCTFail("waited for \(what), and there is \(here ?? chat ?? "\(app.home.value.content)")")
        throw CancellationError()
    }

    func page(where isIt: (Page) -> Bool) async throws -> Screen {
        try await waits("a page") { top.map { isIt($0.page()) } ?? false }
        return try XCTUnwrap(top)
    }

    func sees(_ text: String) async throws {
        try await waits(text) { top?.page().said.contains { $0.contains(text) } ?? false }
    }

    func press(_ label: String) async throws {
        try await waits(label) { top.map { !$0.page().busy && $0.page().pressable[label] != nil } ?? false }
        guard let screen = top, let id = screen.page().pressable[label] else { return }
        screen.press(id: id)
        // No hand is quicker, and a page that is still at the last press takes no other.
        try await Task.sleep(for: .milliseconds(100))
    }

    func write(_ label: String, _ text: String) async throws {
        let screen = try await page { page in page.fields.contains { $0.label == label } }
        let field = screen.page().fields.first { $0.label == label }
        screen.write(id: field?.id ?? "", text: text)
    }

    func goBack() async throws {
        if let page = app.pages.last { app.close(page) }
        try await Task.sleep(for: .milliseconds(100))
    }

    var words: [String] {
        let rows = top?.page().sections.flatMap(\.rows) ?? []
        return rows.compactMap { if case let .words(words) = $0 { words } else { nil } }.first ?? []
    }

    /// The window, and the sheet over it if there is one, once what moves has come to rest.
    func picture(_ name: String) async throws {
        guard let pictures else { return }
        #if os(iOS)
        try await Task.sleep(for: .milliseconds(1500))
        #else
        try await Task.sleep(for: .milliseconds(700))
        #endif
        step += 1
        #if os(iOS)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try image.pngData()?.write(to: pictures.appending(path: String(format: "%02d-%@.png", step, name)))
        #else
        for (window, part) in [(window, ""), (window.attachedSheet, " sheet")] {
            guard let view = window?.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { continue }
            view.cacheDisplay(in: view.bounds, to: image)
            let file = pictures.appending(path: String(format: "%02d-%@%@.png", step, name, part))
            try image.representation(using: .png, properties: [:])?.write(to: file)
        }
        #endif
    }
}

private extension Page {
    var rows: [PageRow] { sections.flatMap(\.rows) }

    /// The words on it, without those that can be pressed.
    var said: [String] {
        [title] + sections.compactMap(\.heading) + [error].compactMap(\.self) + rows.flatMap { row -> [String] in
            switch row {
            case let .heading(text), let .text(text, _): [text]
            case let .link(link): [link.label, link.detail].compactMap(\.self)
            case let .notice(notice): [notice.text]
            default: []
            }
        }
    }

    /// Everything that can be pressed, as what it says and its id.
    var pressable: [String: String] {
        var found = actions.map { ($0.label, $0.id) }
        for row in rows {
            switch row {
            case let .buttons(buttons): found += buttons.map { ($0.label, $0.id) }
            case let .notice(notice): found.append((notice.button.label, notice.button.id))
            case let .found(message): if let button = message.button { found.append((button.label, button.id)) }
            case let .themes(themes): found += themes.map { ($0.name, $0.id) }
            case let .link(link):
                if link.opens { found.append((link.label, link.id)) }
                if let button = link.button { found.append((button.label, button.id)) }
            default: break
            }
        }
        found += (nav?.groups ?? []).flatMap(\.entries).map { ($0.label, $0.id) }
        return Dictionary(found) { first, _ in first }
    }
}

/// Keeps secrets in memory, and has no check of its own, so that the app asks for its PIN.
private final class TestPlatform: Platform {
    private let secrets = Mutex()

    func readSecret(key: String) throws -> String? { secrets.with { $0[key] } }
    func writeSecret(key: String, value: String) throws { secrets.with { $0[key] = value } }
    func deleteSecret(key: String) throws { secrets.with { $0[key] = nil } }
    func isCloudEncrypted() async throws -> Bool { true }
    func readCloud() async throws -> Data? { nil }
    func writeCloud(bytes: Data) async throws {}
    func deleteCloud() async throws {}
    func canCheckOwner() -> Bool { false }
    func isOwner(reason: String) async -> Bool { false }
    func allowReaching(host: String) async -> Bool { false }
    func copy(text: String) {}
    func pickFiles(folder: String) async -> [PickedFile] { [] }
    func choosePlace(name: String) async -> SavePlace { .nowhere }
    func exportFile(path: String, name: String, mimeType: String) async throws -> Bool { false }
    func videoStill(path: String) async -> VideoStill? { nil }
    func pickPicture(folder: String) async -> String? { nil }
    func allowNotifications() async -> Bool { false }
    func showNotification(notification: MessageNotification) {}
    func clearNotifications(server: String, channel: String?) {}
    func pushToken() async -> PushToken? { nil }
    func keepPushKey(server: String, key: PushKey?) {}
    func log(level: LogLevel, line: String) { if level != .info { print(line) } }

    #if os(iOS)
    private let system = ApplePlatform()

    func startDiscovery(kind: String, own: NetworkService, heard: HeardServices) async throws {
        try await system.startDiscovery(kind: kind, own: own, heard: heard)
    }

    func stopDiscovery() async { await system.stopDiscovery() }
    #else
    func startDiscovery(kind: String, own: NetworkService, heard: HeardServices) async throws {}
    func stopDiscovery() async {}
    #endif
}

private final class Mutex: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func with<T>(_ act: (inout [String: String]) -> T) -> T { lock.withLock { act(&values) } }
}
