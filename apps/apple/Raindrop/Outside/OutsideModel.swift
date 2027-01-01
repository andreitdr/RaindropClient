import Foundation
import Observation

/// A place of the system's for a call, which may turn it down.
@MainActor
protocol CallSurface: AnyObject {
    /// Another call begins.
    func begin()
    /// Returns whether it is seen there.
    func show(_ call: Glance) -> Bool
    func end()
}

extension Glance {
    var since: Date? { sinceMs.map { Date(timeIntervalSince1970: Double($0) / 1000) } }

    /// The strongest of not listening, not being heard, and neither.
    var microphone: String { isDeafened ? "speaker.slash.fill" : isHeard ? "mic.fill" : "mic.slash.fill" }

    /// As `4:07` or `1:02:33`.
    func clock(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(since ?? now)))
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds % 60)
            : String(format: "%d:%02d", minutes, seconds % 60)
    }
}

/// Keeps what is shown outside the window current, for as long as the app runs.
@MainActor @Observable
final class OutsideModel {
    private(set) var now: Outside
    /// Whether the system shows the call in a place of its own.
    private(set) var isCallShown = false
    @ObservationIgnored let client: Client
    @ObservationIgnored private var surface: (any CallSurface)?
    @ObservationIgnored private var subscription: Subscription?
    /// After each change.
    @ObservationIgnored var changed: () -> Void = {}

    init(_ client: Client) {
        self.client = client
        now = client.outside()
        subscription = client.subscribeOutside(listener: Heard { [weak self] in self?.update() })
        CallActivityRelay.press = { [client] in client.pressTool(id: $0) }
        if #available(macOS 27.3, *) { surface = CallActivity { [weak self] in self?.update() } }
        update()
    }

    private func update() {
        let before = now
        now = client.outside()
        if before.call == nil, now.call != nil { surface?.begin() }
        if let call = now.call, call.isProminent {
            isCallShown = surface?.show(call) ?? false
        } else {
            surface?.end()
            isCallShown = false
        }
        changed()
    }
}

private final class Heard: Listener {
    private let act: @MainActor () -> Void

    init(_ act: @escaping @MainActor () -> Void) { self.act = act }

    func changed() { Task { await act() } }
}
