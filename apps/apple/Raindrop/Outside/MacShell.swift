#if os(macOS)
import AppKit
import SwiftUI

/// The app without its window: closing that only puts it away while the person wants the app to go on, and a call is seen
/// at the notch or in the menu bar where the system has no place of its own for it.
@MainActor @Observable
final class MacShell: NSObject, NSApplicationDelegate {
    @ObservationIgnored private var model: OutsideModel?
    @ObservationIgnored private var openWindow: () -> Void = {}
    @ObservationIgnored private let island = NotchIsland()
    @ObservationIgnored private var working: (any NSObjectProtocol)?
    @ObservationIgnored private var ticking: Task<Void, Never>?
    /// In the menu bar, unless nothing of the app goes on without the window.
    var isInMenuBar = false
    /// What it says there of a call that is seen nowhere else.
    private(set) var call: Glance?
    private(set) var now = Date.now

    var outside: Outside? { model?.now }
    private var client: Client? { model?.client }

    /// `openWindow` shows the window, whether it is there or not.
    func start(_ client: Client, openWindow: @escaping () -> Void) {
        self.openWindow = openWindow
        guard model == nil else { return }
        let model = OutsideModel(client)
        self.model = model
        model.changed = { [weak self] in self?.show() }
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(show), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        for name in [
            NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
        ] {
            center.addObserver(self, selector: #selector(look), name: name, object: nil)
        }
        show()
        look()
    }

    private var isWindowSeen: Bool {
        NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.canBecomeMain }
    }

    /// A window that closes is still there when that is said.
    @objc private func look() {
        Task {
            client?.setInFront(inFront: NSApp.isActive && isWindowSeen)
            keepAwake()
        }
    }

    @objc private func show() {
        guard let outside else { return }
        let isShown = model?.isCallShown == true
        if let call = outside.call, !isShown, let place = NSScreen.screens.first.flatMap(NotchPlace.init) {
            island.show(call, at: place) { [weak self] in self?.press($0) } open: { [weak self] in self?.openCall() }
        } else {
            island.hide()
        }
        call = isShown || island.isShown ? nil : outside.call
        isInMenuBar = outside.keepsRunning || call != nil
        tick()
        keepAwake()
    }

    private func tick() {
        guard call != nil else {
            ticking?.cancel()
            ticking = nil
            return
        }
        guard ticking == nil else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                self?.now = .now
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The system slows down an app that nobody sees, and with it what keeps this person online. It may still sleep.
    private func keepAwake() {
        let isWorking = outside?.call != nil || (outside?.keepsRunning == true && !isWindowSeen)
        if isWorking, working == nil {
            working = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "In a call, or connected without a window"
            )
        } else if !isWorking, let working {
            ProcessInfo.processInfo.endActivity(working)
            self.working = nil
        }
    }

    // MARK: What is pressed

    func bringBack() {
        NSApp.activate()
        openWindow()
        for window in NSApp.windows where window.isMiniaturized { window.deminiaturize(nil) }
    }

    func openCall() {
        bringBack()
        client?.openCall()
    }

    func openSettings() {
        bringBack()
        client?.openSettings()
    }

    func press(_ tool: String) { client?.pressTool(id: tool) }

    // MARK: The app

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { outside?.keepsRunning != true }

    func applicationWillTerminate(_: Notification) {
        client?.leaveCall()
        if #available(macOS 27.3, *) { CallActivity.endAll() }
    }
}

/// The app's mark, or a call as the menu bar shows such things: the microphone, and how long it has lasted.
struct MenuBarLabel: View {
    let shell: MacShell

    var body: some View {
        if let call = shell.call {
            Image(systemName: call.microphone)
            Text(call.isReconnecting ? "Reconnecting…" : call.clock(at: shell.now)).monospacedDigit()
        } else {
            Image("MenuBarIcon").accessibilityLabel("Raindrop")
        }
    }
}

struct MenuBarMenu: View {
    let shell: MacShell

    var body: some View {
        Button("Open Raindrop") { shell.bringBack() }
        if let call = shell.outside?.call {
            Divider()
            Text(call.title)
            if !call.place.isEmpty { Text(call.place) }
            Button(call.isHeard ? "Mute" : "Unmute") { shell.press("voice.mute") }
            Button(call.isDeafened ? "Undeafen" : "Deafen") { shell.press("voice.deafen") }
            Button("Leave Call") { shell.press("leave") }
        }
        Divider()
        if shell.outside?.isUnlocked == true {
            Button("Settings…") { shell.openSettings() }.keyboardShortcut(",")
        }
        Button("Quit Raindrop") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
#endif
