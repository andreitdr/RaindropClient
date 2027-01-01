#if os(macOS)
import AppKit
import SwiftUI

/// Where a screen's camera is, and how high the menu bar beside it. A screen without one has no such place.
struct NotchPlace: Equatable {
    let screen: NSRect
    let width: CGFloat
    let height: CGFloat

    init(screen: NSRect, width: CGFloat, height: CGFloat) {
        (self.screen, self.width, self.height) = (screen, width, height)
    }

    init?(_ screen: NSScreen) {
        let height = screen.safeAreaInsets.top
        guard height > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        let width = screen.frame.width - left.width - right.width
        guard width > 0 else { return nil }
        self.init(screen: screen.frame, width: width, height: height)
    }

    /// How far the island reaches into the menu bar on each side. What is under it there cannot be clicked.
    static let wing: CGFloat = 60

    var small: NSSize { NSSize(width: width + 2 * Self.wing, height: height) }
    var large: NSSize { NSSize(width: max(small.width, 380), height: height + 86) }

    /// Hanging from the top, in the middle.
    func frame(_ size: NSSize) -> NSRect {
        NSRect(origin: NSPoint(x: screen.midX - size.width / 2, y: screen.maxY - size.height), size: size)
    }
}

/// Where the app shows a call that the system does not: around a notch, and in the menu bar for every screen without one,
/// such as the one beside a MacBook.
struct CallPlaces: Equatable {
    var notch: NotchPlace?
    var isInMenuBar = false

    init(isShownBySystem: Bool, screens: [NotchPlace?]) {
        guard !isShownBySystem else { return }
        notch = screens.lazy.compactMap { $0 }.first
        isInMenuBar = notch == nil || screens.contains(nil)
    }
}

@MainActor @Observable
final class NotchModel {
    var call: Glance
    var isLarge = false
    let place: NotchPlace
    let press: (String) -> Void
    let open: () -> Void

    init(call: Glance, place: NotchPlace, press: @escaping (String) -> Void, open: @escaping () -> Void) {
        (self.call, self.place, self.press, self.open) = (call, place, press, open)
    }
}

/// The call around the notch: whether the person is heard on the left, and how long it has lasted on the right. Under the
/// pointer it grows into all of it, with its buttons.
struct NotchView: View {
    let model: NotchModel

    var body: some View {
        let call = model.call, size = model.isLarge ? model.place.large : model.place.small
        let shape = NotchShape(radius: model.isLarge ? 22 : 10)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Image(systemName: call.microphone)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(call.isHeard && !call.isDeafened ? .white : .red)
                    .frame(width: NotchPlace.wing)
                Spacer(minLength: 0)
                clock.frame(width: NotchPlace.wing)
            }
            .frame(width: size.width, height: model.place.height)
            // Always there, where it will be: the island only uncovers it, so that nothing slides in.
            details
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .frame(width: model.place.large.width, alignment: .leading)
                .opacity(model.isLarge ? 1 : 0)
                .allowsHitTesting(model.isLarge)
                .accessibilityHidden(!model.isLarge)
        }
        .foregroundStyle(.white)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(.black, in: shape)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeOut(duration: 0.2), value: model.isLarge)
    }

    @ViewBuilder private var clock: some View {
        if model.call.isReconnecting {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)
        } else if let since = model.call.since {
            Text(since, style: .timer).font(.system(size: 12, weight: .medium)).monospacedDigit().lineLimit(1)
        }
    }

    private var details: some View {
        let call = model.call
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(call.isReconnecting ? "Reconnecting…" : call.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if !call.place.isEmpty { Text(call.place).foregroundStyle(.gray).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if call.isSharing { Image(systemName: "rectangle.on.rectangle").help("You are sharing your screen") }
                if call.hasCamera { Image(systemName: "video.fill").help("Your camera is on") }
                if call.isEncrypted { Image(systemName: "lock.fill").help("End-to-end encrypted") }
                if call.people > 0 {
                    Label("\(call.people)", systemImage: "person.2.fill").help("\(call.people) in the call")
                }
            }
            .font(.system(size: 11))
            HStack(spacing: 10) {
                button(call.isHeard ? "mic.fill" : "mic.slash.fill", call.isHeard ? "Mute" : "Unmute", !call.isHeard) {
                    model.press("voice.mute")
                }
                button(
                    call.isDeafened ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    call.isDeafened ? "Undeafen" : "Deafen", call.isDeafened
                ) { model.press("voice.deafen") }
                button("phone.down.fill", "Leave call", true) { model.press("leave") }
                Spacer(minLength: 0)
                button("macwindow", "Open Raindrop", false, model.open)
            }
        }
    }

    private func button(_ symbol: String, _ label: String, _ isAlarming: Bool, _ press: @escaping () -> Void) -> some View {
        Button(action: press) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(isAlarming ? .red : Color(white: 0.22), in: .circle)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Square where it meets the edge of the screen, and round below.
private struct NotchShape: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius).path(in: rect)
    }
}

/// Above the menu bar on every space, and over apps that fill the screen. It never takes the keyboard from whatever the
/// person works in.
private final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        (isFloatingPanel, isOpaque, hasShadow, isMovable) = (true, false, false, false)
        (hidesOnDeactivate, isReleasedWhenClosed) = (false, false)
        backgroundColor = .clear
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the first click, as its window is never the one in front.
private final class NotchHost: NSHostingView<NotchView> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

/// Hears of the pointer whatever app is in front, which SwiftUI only does for its own.
private final class NotchTracker: NSView {
    var hovers: (Bool) -> Void = { _ in }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self))
    }

    override func mouseEntered(with _: NSEvent) { hovers(true) }
    override func mouseExited(with _: NSEvent) { hovers(false) }
}

@MainActor
final class NotchIsland {
    private lazy var panel = NotchPanel()
    private var model: NotchModel?
    private var host: NSView?
    /// The pointer has to stay for a moment, so that nothing opens when it only passes.
    private var waiting: Task<Void, Never>?

    var isShown: Bool { model != nil }

    func show(_ call: Glance, at place: NotchPlace, press: @escaping (String) -> Void, open: @escaping () -> Void) {
        if let model, model.place == place {
            model.call = call
            return
        }
        let model = NotchModel(call: call, place: place, press: press, open: open)
        let tracker = NotchTracker(), host = NotchHost(rootView: NotchView(model: model))
        tracker.hovers = { [weak self] in self?.hovers($0) }
        panel.contentView = tracker
        tracker.addSubview(host)
        (self.model, self.host) = (model, host)
        resize(place.small, place)
        panel.orderFrontRegardless()
    }

    func hide() {
        waiting?.cancel()
        guard model != nil else { return }
        (model, host) = (nil, nil)
        panel.orderOut(nil)
        panel.contentView = nil
    }

    /// The view is always as large as it can be, and hangs from the top in the middle. The panel only shows more or less
    /// of it, so that the menu bar beside a small one can be clicked.
    private func resize(_ size: NSSize, _ place: NotchPlace) {
        panel.setFrame(place.frame(size), display: false)
        let large = place.large
        host?.frame = NSRect(origin: NSPoint(x: (size.width - large.width) / 2, y: size.height - large.height), size: large)
        panel.display()
    }

    private func hovers(_ isInside: Bool) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(isInside ? 150 : 350))
            guard !Task.isCancelled, let self, let model, model.isLarge != isInside else { return }
            if isInside { resize(model.place.large, model.place) }
            model.isLarge = isInside
            guard !isInside else { return }
            // Once it is small again.
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled, self.model === model, !model.isLarge { resize(model.place.small, model.place) }
        }
    }
}
#endif
