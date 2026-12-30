import SwiftUI
import XCTest
#if os(iOS)
@testable import Raindrop
#endif

/// Uses the app as a person would, with the system it asks things of kept in memory. The server to join is named by
/// `RAINDROP_TEST_SERVER` (`cargo run -p raindrop_testing --example serve` prints one), and pictures of each step go to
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
        try await walk.picture("server")

        walk.app.client.openSettings()
        try await walk.press("Dark")
        try await walk.picture("dark")
        try await walk.press("Match system")
        try await walk.press("Identity & devices")
        try await walk.sees("This is your only device.")
        try await walk.picture("identity")
        try await walk.press("Authenticator")
        try await walk.write("PIN", "246810")
        try await walk.press("Confirm")
        try await walk.sees("Scan this with an authenticator app")
        try await walk.picture("authenticator")
        try await walk.press("Cancel")
        if walk.app.pages.last?.page.nav == nil { try await walk.goBack() }
        try await walk.press("Home")
        try await walk.sees("End-to-end encrypted on Home")
        try await walk.picture("server settings")
        #if os(macOS)
        walk.window.setContentSize(NSSize(width: 480, height: 720))
        try await walk.waits("one column") { walk.app.pages.last?.page.nav == nil }
        try await walk.picture("narrow")
        #endif
    }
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

    func waits(_ what: String, until isSo: () -> Bool) async throws {
        for _ in 0 ..< 600 {
            if isSo() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("waited for \(what), and there is \(top?.page().title ?? "nothing"): \(top?.page().said ?? [])")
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
        try await Task.sleep(for: .milliseconds(1500))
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
    func canCheckOwner() -> Bool { false }
    func isOwner(reason: String) async -> Bool { false }
    func allowReaching(host: String) async -> Bool { false }
    func copy(text: String) {}
    func log(level: LogLevel, line: String) { if level != .info { print(line) } }
}

private final class Mutex: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func with<T>(_ act: (inout [String: String]) -> T) -> T { lock.withLock { act(&values) } }
}
