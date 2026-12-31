import ActivityKit
import Foundation

/// The call as a Live Activity. The system starts one only while the app is in front, keeps it for eight hours at most,
/// and has the person turn them off or swipe one away, which then stays away for the rest of the call.
@available(macOS 27.3, *)
@MainActor
final class CallActivity: CallSurface {
    private var current: Activity<CallActivityAttributes>?
    private var shown: CallActivityAttributes.ContentState?
    private var isUnwanted = false
    /// Each change waits for the one before, so that a quick mute and unmute do not arrive the wrong way round.
    private var last: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    /// It went away by itself, or may be shown again.
    private let changed: () -> Void

    init(changed: @escaping () -> Void) {
        self.changed = changed
        // Left by a run that was killed: there is no call behind them.
        last = Task.detached { await Self.endEach() }
        Task { [weak self] in
            for await _ in ActivityAuthorizationInfo().activityEnablementUpdates { self?.changed() }
        }
    }

    func begin() { isUnwanted = false }

    func show(_ call: Glance) -> Bool {
        let state = CallActivityAttributes.ContentState(call), content = ActivityContent(state: state, staleDate: nil)
        if let current {
            if current.activityState == .active {
                if state != shown {
                    shown = state
                    then(current.id) { await $0.update(content) }
                }
                return true
            }
            forget()
        }
        guard !isUnwanted, ActivityAuthorizationInfo().areActivitiesEnabled,
              let started = try? Activity.request(attributes: CallActivityAttributes(), content: content, pushType: nil)
        else { return false }
        (current, shown) = (started, state)
        watching = Task { [weak self] in
            for await state in started.activityStateUpdates where state == .dismissed || state == .ended {
                guard let self, current?.id == started.id else { return }
                forget()
                changed()
                return
            }
        }
        return true
    }

    func end() {
        guard let ending = current else { return }
        forget()
        then(ending.id) { await $0.end(nil, dismissalPolicy: .immediate) }
    }

    /// The app ends too, and waits a second at most. What is still there then is ended when it next starts.
    nonisolated static func endAll() {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await endEach()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    private nonisolated static func endEach() async {
        for left in Activity<CallActivityAttributes>.activities { await left.end(nil, dismissalPolicy: .immediate) }
    }

    /// Whatever is not ended here was sent away by the person, or by the system.
    private func forget() {
        (current, shown, isUnwanted) = (nil, nil, true)
        watching?.cancel()
    }

    /// An activity stays on whichever thread it was found, so it is found again by its id.
    private func then(
        _ id: String, _ change: @escaping @Sendable (Activity<CallActivityAttributes>) async -> Void
    ) {
        let before = last
        last = Task.detached {
            await before?.value
            for activity in Activity<CallActivityAttributes>.activities where activity.id == id { await change(activity) }
        }
    }
}

@available(macOS 27.3, *)
private extension CallActivityAttributes.ContentState {
    init(_ call: Glance) {
        self.init(
            title: call.title, place: call.place, since: call.since, isHeard: call.isHeard, isDeafened: call.isDeafened,
            isReconnecting: call.isReconnecting, people: Int(call.people), isSharing: call.isSharing,
            hasCamera: call.hasCamera, isEncrypted: call.isEncrypted
        )
    }
}
