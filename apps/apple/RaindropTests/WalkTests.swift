#if os(iOS)
import ActivityKit
#endif
import AVFoundation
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
        let walk = try Walk()
        try await begin(walk, at: address)
        try await talk(walk)

        walk.app.client.openSettings()
        try await walk.press("Dark")
        try await walk.picture("dark")
        try await walk.press("Match system")
        try await makeItTheirOwn(walk)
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

extension WalkTests {
    /// `RAINDROP_TEST_CALL` names a server where Bob sits in a call: `cargo run -p raindrop_company call`.
    func testAPersonJoinsACall() async throws {
        guard let address = ProcessInfo.processInfo.environment["RAINDROP_TEST_CALL"] else {
            throw XCTSkip("RAINDROP_TEST_CALL names no server")
        }
        let walk = try Walk(pictures: "RAINDROP_CALL_PICTURES")
        try await begin(walk, at: address)
        try await call(walk)
    }

    /// `RAINDROP_TEST_STORY` names a server with Dora on it, which ends when she is told good night:
    /// `cargo run -p raindrop_company story`.
    func testAPersonStaysForLong() async throws {
        guard let address = ProcessInfo.processInfo.environment["RAINDROP_TEST_STORY"] else {
            throw XCTSkip("RAINDROP_TEST_STORY names no server")
        }
        let walk = try Walk(pictures: "RAINDROP_STORY_PICTURES")
        try await begin(walk, at: address)
        try await stay(walk)
    }
}

/// What is seldom seen: a conversation of many pages, a contact whose key has changed, and a server that is gone.
@MainActor
private func stay(_ walk: Walk) async throws {
    let last = 240
    let line = { (number: Int) in "Line \(number) of a long story." }
    let open = { (name: String) in
        guard case let .server(server) = walk.app.home.value.content,
              case let .channels(sections, _, _) = server.sidebar().list,
              let channel = sections.flatMap(\.channels).first(where: { $0.title == name })
        else { return }
        server.openChannel(id: channel.id)
    }
    try await walk.says("Hello!")
    try await walk.hears("Say something back whenever you like.")
    try await walk.says("Tell me a story.")
    try await walk.hears(line(last))
    try await walk.picture("a long story")
    // Opened again it has one page, of 50, and what is pinned is on none that is read back for it.
    open("recipes")
    try await walk.waits("the other channel") { walk.chat?.state().title == "recipes" }
    open("general")
    try await walk.hears(line(last))
    let welcome = { walk.rows.first { $0.message.isPinned } }
    walk.app.client.pressTool(id: "messages.pins")
    let pins = try await walk.page { $0.rows.contains { if case .found = $0 { true } else { false } } }
    let found = pins.page().rows.compactMap { if case let .found(found) = $0 { found.id } else { nil } }
    pins.press(id: found[0])
    try await walk.waits("the welcome") { welcome()?.message.isHighlighted == true }
    try await walk.picture("long ago")
    try walk.chat?.press(button: XCTUnwrap(walk.chat?.state().toPresent?.id))
    try await walk.hears(line(last))

    // Nothing on the screen moves when an older page comes.
    for first in [last - 49, last - 99] {
        let list = try XCTUnwrap(walk.list)
        try await Task.sleep(for: .seconds(1))
        list.move(to: list.length - list.visible.height)
        try await Task.sleep(for: .milliseconds(300))
        let (before, length) = (list.visible.minY, list.length)
        let chat = try XCTUnwrap(walk.chat)
        chat.act(row: chat.rows().rows[0].id, action: "older")
        try await walk.waits("an older page") { walk.message(line(first - 1)) != nil && list.length > length + 100 }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(list.visible.minY, before, accuracy: 60, "the list moved")
        try await walk.picture("an older page")
    }

    try await walk.says("Show me another key.")
    try await walk.waits("the changed key") { walk.chat?.state().notices.isEmpty == false }
    walk.list?.move(to: 0)
    try await walk.picture("another key")
    let notice = try XCTUnwrap(walk.chat?.state().notices.first)
    XCTAssert(notice.text.hasPrefix("dora's security key changed."), notice.text)
    walk.chat?.press(button: notice.button.id)
    try await walk.sees("they replaced their identity with their recovery words")
    try await walk.picture("review")
    try await walk.press("Accept new key")
    try await walk.waits("it is accepted") { walk.chat?.state().notices.isEmpty == true }
    try await walk.picture("trusted")

    // Until it was accepted this device was out of the channel's encryption. From now on it reads her again.
    try await walk.says("Good night.")
    try await walk.hears("Sleep well.")
    // The server is gone a moment later.
    try await Task.sleep(for: .seconds(2))
    try await walk.says("Is anybody there?")
    let unsent = { walk.message("Is anybody there?")?.message.failure }
    try await walk.waits("it is not sent") { unsent() != nil }
    try await walk.picture("not sent")
    let row = try XCTUnwrap(walk.message("Is anybody there?")).id
    walk.chat?.act(row: row, action: "retry")
    try await Task.sleep(for: .seconds(1))
    try await walk.waits("it is still not sent") { unsent() != nil }
    walk.chat?.act(row: row, action: "discard")
    try await walk.waits("it is discarded") { walk.message("Is anybody there?") == nil }
    try await walk.picture("discarded")
}

/// Another theme, and on a window with room for it another layout.
@MainActor
private func makeItTheirOwn(_ walk: Walk) async throws {
    try await walk.press("New theme")
    try await walk.write("Chat background", "FFE8D0")
    try await walk.picture("new theme")
    try await walk.press("Save")
    // A copy of the one that the system's look asks for.
    let copy = walk.app.paint.dark ? "Dark copy" : "Light copy"
    try await walk.waits("the theme") { walk.top?.page().pressable[copy] != nil }
    try await walk.picture("own theme")
    try await walk.press("Delete")
    try await walk.sees("This removes the theme from every device that shares this install.")
    try await walk.press("Delete")
    try await walk.waits("the theme gone") { walk.top?.page().pressable[copy] == nil }
    #if os(macOS)
    try await walk.press("Layout")
    try await walk.press("Customize layout")
    let editor = try await walk.page { $0.look == .layout }
    try await walk.picture("layout editor")
    let others = ["voice.screen", "voice.speakerphone", "server.add", "messages.search", "messages.pins", "members.toggle"]
    for button in others { editor.dropOnto(drag: "button \(button)", onto: .after(pane: "channels")) }
    let isCrowded = { editor.page().draft?.panes.contains { $0.crowded != nil } ?? false }
    let canSave = { editor.page().actions.contains { $0.id == "save" && $0.enabled } }
    try await walk.waits("too many buttons") { isCrowded() && !canSave() }
    try await walk.picture("layout crowded")
    editor.slide(id: "width channels", value: 400)
    try await walk.waits("room for them") { !isCrowded() && canSave() }
    try await walk.picture("layout widened")
    editor.slide(id: "width channels", value: 220)
    try await walk.waits("too many again") { isCrowded() && !canSave() }
    try await walk.picture("layout narrowed")
    try await walk.press("Reset to default")
    try await walk.waits("the usual buttons") { !isCrowded() }
    editor.dropOnto(drag: "button voice.screen", onto: .after(pane: "content"))
    editor.dropOnto(drag: "pane members", onto: .before(pane: "servers"))
    try await walk.waits("another order") { editor.page().draft?.panes.first?.kind == .members }
    try await walk.picture("layout changed")
    try await walk.press("Save")
    try await walk.sees("Using your own layout on every server.")
    try await walk.press("Customize layout")
    try await walk.press("Reset to default")
    try await walk.press("Save")
    try await walk.sees("Move, resize and hide panes and buttons in the main view.")
    #endif
}

/// Somebody new comes to the server at this address.
@MainActor
private func begin(_ walk: Walk, at address: String) async throws {
    let parts = address.split(separator: ":").map(String.init)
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
}

/// Comes into Bob's call, looks at him and at what he shows, and is seen.
@MainActor
private func call(_ walk: Walk) async throws {
    guard case let .server(server) = walk.app.home.value.content else { return XCTFail("no server is open") }
    var lounge: SidebarChannel?
    try await walk.waits("the lounge") {
        guard case let .channels(sections, _, _) = server.sidebar().list else { return false }
        lounge = sections.flatMap(\.channels).first { $0.title == "Lounge" && $0.callers.count == 2 }
        return lounge != nil
    }
    try server.openChannel(id: XCTUnwrap(lounge).id)
    try await walk.waits("the way in") { if case .join = walk.voice?.state().foot { true } else { false } }
    try await walk.picture("lounge")
    let voice = try XCTUnwrap(walk.voice)
    voice.press(id: "join")
    try await walk.waits("the call") { walk.app.bars.value.call?.label == "Voice connected" }
    try await walk.waits("Bob's offer") { voice.state().cards.first?.isStarting == false }
    try await walk.waits("Bob's camera") { voice.state().tiles.contains { if case .camera = $0.look { true } else { false } } }
    try await walk.picture("in the call")
    try await lookFromOutside(walk)
    try voice.press(id: XCTUnwrap(voice.state().cards[0].button).id)
    try await walk.waits("the share") { voice.state().stage != nil }
    try await Task.sleep(for: .seconds(2))
    try await walk.picture("a share")
    let bob = try XCTUnwrap(voice.state().stage).member
    voice.press(id: "full \(bob)")
    try await walk.waits("it large") { walk.app.fullShare?.feed != nil }
    try await walk.picture("full view")
    walk.app.client.closeFullShare()
    voice.press(id: "unwatch \(bob)")

    walk.app.client.pressTool(id: "voice.camera")
    let camera = try await walk.page { page in
        page.rows.contains { if case .preview(.live) = $0 { true } else { false } }
    }
    camera.choose(id: "effect", option: "blur")
    try await walk.waits("the blur") {
        camera.page().rows.contains { if case let .slider(slider) = $0 { slider.id == "strength" } else { false } }
    }
    try await Task.sleep(for: .seconds(2))
    try await walk.picture("camera")
    try await walk.press("Turn camera on")
    try await walk.waits("herself") { walk.app.bars.value.person.contains { $0.label == "Turn camera off" } }
    try await Task.sleep(for: .seconds(1))
    try await walk.picture("cameras")

    walk.app.client.pressTool(id: "voice.screen")
    #if os(macOS)
    try await walk.sees("Also share this computer's sound")
    try await walk.page { _ in true }.choose(id: "kind", option: "windows")
    try await walk.waits("the windows") { walk.app.dialogs.last?.page.rows.contains { if case .sources = $0 { true } else { false } } == true }
    try await walk.press("Holiday pictures")
    try await walk.picture("what to share")
    try await walk.press("Share")
    #else
    try await walk.sees("Next, choose Raindrop and tap Start Broadcast.")
    try await walk.picture("what to share")
    try await walk.press("Continue")
    #endif
    try await walk.waits("what is shared") { voice.state().ownShare != nil }
    try await walk.picture("sharing")
    walk.app.client.pressTool(id: "voice.screen")
    walk.app.client.pressTool(id: "voice.camera")

    voice.openCaller(member: bob)
    try await walk.sees("Only for you — they are not told")
    try await walk.picture("bob's menu")
    try await walk.press("Close")
    walk.app.client.openSettings()
    let settings = try await walk.page { !$0.sections.isEmpty }
    if settings.page().nav != nil { try await walk.press("Voice & video") }
    try await walk.sees("Camera & effects")
    try await walk.picture("voice settings")
    try await walk.goBack()
    walk.app.client.pressTool(id: "leave")
    try await walk.waits("no call") { walk.app.bars.value.call == nil }
}

/// The call as it is seen without the window.
@MainActor
private func lookFromOutside(_ walk: Walk) async throws {
    #if os(macOS)
    let shell = MacShell()
    shell.start(walk.app.client) {}
    try await walk.waits("the call outside") { shell.outside?.call?.title == "In Lounge" }
    XCTAssertTrue(shell.isInMenuBar)
    XCTAssertFalse(shell.applicationShouldTerminateAfterLastWindowClosed(NSApp))
    let call = try XCTUnwrap(shell.outside?.call)
    XCTAssertEqual(call.place, "Home")
    XCTAssertTrue(call.isEncrypted)
    // Most Macs have no notch, so this one is made up.
    let place = NotchPlace(screen: NSRect(x: 0, y: 0, width: 1512, height: 982), width: 185, height: 32)
    let notch = NotchModel(call: call, place: place, press: { _ in }, open: {})
    try walk.draw(NotchView(model: notch).frame(width: 420, height: 130), "notch")
    notch.isLarge = true
    try walk.draw(NotchView(model: notch).frame(width: 420, height: 130), "notch opened")
    try walk.draw(CallPill(call: call, now: .now).padding(4), "menu bar")
    shell.press("voice.mute")
    try await walk.waits("silence outside") { shell.outside?.call?.isHeard == false }
    shell.press("voice.mute")
    try await walk.waits("a voice outside") { shell.outside?.call?.isHeard == true }
    #else
    let outside = OutsideModel(walk.app.client)
    try await walk.waits("the live activity") { outside.isCallShown }
    XCTAssertEqual(shownOutside?.title, "In Lounge")
    XCTAssertEqual(shownOutside?.isHeard, true)
    CallActivityRelay.press?("voice.mute")
    try await walk.waits("silence outside") { shownOutside?.isHeard == false }
    CallActivityRelay.press?("voice.mute")
    try await walk.waits("a voice outside") { shownOutside?.isHeard == true }
    if let seconds = ProcessInfo.processInfo.environment["RAINDROP_TEST_HOLD"].flatMap(Double.init) {
        // Time to look at it from outside.
        let task = UIApplication.shared.beginBackgroundTask()
        try await Task.sleep(for: .seconds(seconds))
        UIApplication.shared.endBackgroundTask(task)
    }
    #endif
}

#if os(iOS)
/// What the system was given of the call.
private var shownOutside: CallActivityAttributes.ContentState? {
    Activity<CallActivityAttributes>.activities.first { $0.activityState == .active }?.content.state
}
#endif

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
    chat.write(version: chat.composer().version, before: "Hello! Is ", after: " there?")
    chat.write(version: chat.composer().version, before: "Hello! Is @b", after: " there?")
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
    walk.app.client.pressTool(id: "messages.pins")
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
    chat.write(version: chat.composer().version, before: "On second thought…", after: "")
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
    private let pictures: URL?
    private var step = 0

    /// `pictures` is where the folder for them is named.
    init(pictures: String = "RAINDROP_PICTURES") throws {
        self.pictures = ProcessInfo.processInfo.environment[pictures].map { URL(filePath: $0) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let folder = folder
        func host(_ system: HostSystem, _ name: String) -> Host {
            Host(system: system, name: name, folder: folder.path, cache: folder.appending(path: "cache").path, isSilent: true)
        }
        #if os(macOS)
        app = AppModel(platform: TestPlatform(), calls: PaintedCalls(), host: host(.macos, "Laptop"))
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
        app = AppModel(platform: TestPlatform(), calls: PaintedCalls(), host: host(.ios, "Phone"))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = UIWindow(windowScene: try XCTUnwrap(scene))
        window.rootViewController = UIHostingController(rootView: WindowView().environment(app))
        window.makeKeyAndVisible()
        #endif
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// What the person has to answer first.
    var top: Screen? {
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

    /// The voice channel that is open.
    var voice: VoiceView? {
        guard case let .server(view) = app.home.value.content, case let .voice(voice) = view.main() else { return nil }
        return voice
    }

    var rows: [(id: String, message: MessageRow)] {
        guard let chat else { return [] }
        return chat.rows().rows.compactMap {
            if case let .message(message) = chat.row(id: $0.id) { ($0.id, message) } else { nil }
        }
    }

    /// The list of messages.
    var list: NewestFirstScrollView? {
        #if os(macOS)
        func find(_ view: NSView?) -> NewestFirstScrollView? {
            view as? NewestFirstScrollView ?? view?.subviews.lazy.compactMap(find).first
        }
        return find(window.contentView)
        #else
        func find(_ view: UIView?) -> NewestFirstScrollView? {
            view as? NewestFirstScrollView ?? view?.subviews.lazy.compactMap(find).first
        }
        return find(window)
        #endif
    }

    /// Writes a message, once the last one is on its way.
    func says(_ text: String) async throws {
        try await waits("a place to write") { chat?.composer().canWrite == true }
        guard let chat else { return }
        chat.write(version: chat.composer().version, before: text, after: "")
        try await waits("a way to send") { chat.composer().canSend }
        chat.send()
    }

    func hears(_ text: String) async throws {
        try await waits(text) { message(text) != nil }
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
    #if os(macOS)
    /// A picture of a view that is in no window of the app's.
    func draw(_ look: some View, _ name: String) throws {
        guard let pictures else { return }
        let view = NSHostingView(rootView: look)
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        step += 1
        let file = pictures.appending(path: String(format: "%02d-%@.png", step, name))
        try image.representation(using: .png, properties: [:])?.write(to: file)
    }
    #endif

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
            drawFeeds(in: view, on: image)
            let file = pictures.appending(path: String(format: "%02d-%@%@.png", step, name, part))
            try image.representation(using: .png, properties: [:])?.write(to: file)
        }
        #endif
    }
}

#if os(macOS)
/// A picture of a window leaves out the layers that the system draws moving pictures on.
@MainActor
private func drawFeeds(in view: NSView, on image: NSBitmapImageRep) {
    guard #available(macOS 14.4, *), let context = NSGraphicsContext(bitmapImageRep: image) else { return }
    func draw(_ part: NSView) {
        for case let layer as AVSampleBufferDisplayLayer in part.layer?.sublayers ?? [] {
            guard let shown = layer.sampleBufferRenderer.displayedPixelBuffer() else { continue }
            var place = view.convert(part.bounds, from: part)
            if view.isFlipped { place.origin.y = view.bounds.height - place.maxY }
            let size = CGSize(width: CVPixelBufferGetWidth(shown), height: CVPixelBufferGetHeight(shown))
            NSCIImageRep(ciImage: CIImage(cvPixelBuffer: shown)).draw(in: AVMakeRect(aspectRatio: size, insideRect: place))
        }
        part.subviews.forEach(draw)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    draw(view)
    NSGraphicsContext.restoreGraphicsState()
}
#endif

private extension Page {
    var rows: [PageRow] { sections.flatMap(\.rows) }

    var draft: LayoutDraft? {
        for case let .layout(draft, _) in rows { return draft }
        return nil
    }

    /// The words on it, without those that can be pressed.
    var said: [String] {
        [title] + sections.compactMap(\.heading) + [error].compactMap(\.self) + rows.flatMap { row -> [String] in
            switch row {
            case let .heading(text), let .text(text, _): [text]
            case let .link(link): [link.label, link.detail].compactMap(\.self)
            case let .notice(notice): [notice.text]
            case let .switch(_, label, detail, _, _): [label, detail].compactMap(\.self)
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
            case let .themes(themes, button):
                found += themes.map { ($0.name, $0.id) } + themes.flatMap(\.buttons).map { ($0.label, $0.id) }
                found.append((button.label, button.id))
            case let .sources(sources): found += sources.map { ($0.name, $0.id) }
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

/// A camera and a screen that are painted, and no sound.
private final class PaintedCalls: CallSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var painting: [String: Bool] = [:]

    func loadEngine() {}
    func cameras() async -> [SystemCamera] { [SystemCamera(id: "1", name: "Built-in camera", isFront: true)] }

    func startCamera(wanted: CameraWish, film: CallFilm) async throws {
        paint("camera", Int(wanted.width), Int(wanted.height), film)
    }

    func stopCamera() async { end("camera") }

    func screens() async throws -> [SystemScreen]? {
        let picture = Self.picture(320, 180, at: 0)
        return [
            SystemScreen(id: "1", name: "Screen 1", isWindow: false, path: nil, picture: picture),
            SystemScreen(id: "2", name: "Holiday pictures", isWindow: true, path: nil, picture: picture),
            SystemScreen(
                id: "3", name: "Notes, and a name that is longer than its tile", isWindow: true, path: nil, picture: nil
            ),
        ]
    }

    func prepareScreen(withSound _: Bool) async -> Bool { true }
    func startScreen(wanted: ScreenWish, film: CallFilm) async throws -> ScreenBegun {
        paint("screen", 1280, 720, film)
        return ScreenBegun(hasSound: wanted.withSound, noSound: nil)
    }

    func setScreenSound(on: Bool) async -> Bool { on }
    func noScreenSound() -> WithoutSound? { nil }
    func browsers() -> [SystemBrowser] { [] }
    func openPage(path _: String, url _: String) throws {}
    func stopScreen() async { end("screen") }
    func beginSound(isLoud _: Bool) async -> Bool { true }
    func setLoud(isLoud _: Bool) {}
    func endSound() {}

    private func end(_ what: String) { lock.withLock { painting[what] = false } }
    private func goesOn(_ what: String) -> Bool { lock.withLock { painting[what] == true } }

    private func paint(_ what: String, _ width: Int, _ height: Int, _ film: CallFilm) {
        lock.withLock { painting[what] = true }
        Thread.detachNewThread { [self] in
            var time = 0.0
            while goesOn(what) {
                autoreleasepool {
                    guard let context = Self.context(width, height) else { return }
                    Self.draw(context, at: time)
                    guard let data = context.data else { return }
                    let plane = PicturePlane(
                        address: UInt64(UInt(bitPattern: data)), stride: UInt32(context.bytesPerRow)
                    )
                    film.take(width: UInt32(width), height: UInt32(height), format: .bgra, planes: [plane])
                }
                time += 0.1
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
    }

    /// Somebody in front of a striped wall, who sways a little.
    private static func draw(_ context: CGContext, at time: Double) {
        let (width, height) = (CGFloat(context.width), CGFloat(context.height))
        for stripe in 0 ..< 16 {
            context.setFillColor(red: 0.35, green: 0.3, blue: stripe % 2 == 0 ? 0.55 : 0.7, alpha: 1)
            context.fill([CGRect(x: CGFloat(stripe) * width / 16, y: 0, width: width / 16 + 1, height: height)])
        }
        let middle = width * (0.5 + 0.03 * sin(time))
        context.setFillColor(red: 0.18, green: 0.36, blue: 0.38, alpha: 1)
        context.fillEllipse(in: CGRect(x: middle - height * 0.42, y: -height * 0.48, width: height * 0.84, height: height * 0.9))
        context.setFillColor(red: 0.91, green: 0.72, blue: 0.58, alpha: 1)
        context.fillEllipse(in: CGRect(x: middle - height * 0.17, y: height * 0.41, width: height * 0.34, height: height * 0.36))
    }

    private static func picture(_ width: Int, _ height: Int, at time: Double) -> Data? {
        guard let context = context(width, height) else { return nil }
        draw(context, at: time)
        return context.makeImage()?.jpeg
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
