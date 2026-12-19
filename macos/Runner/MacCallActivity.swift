import ActivityKit
import FlutterMacOS
import Foundation

/// The call as a Live Activity on macOS 27.3 and later — in the Dynamic Island
/// on a Mac that has one, in the menu bar on every other — drawn by the
/// RaindropLiveActivity extension, the same source as iOS's
/// (`apple/RaindropLiveActivity/`).
///
/// [RaindropShell] decides when to ask for it and shows the call itself (at
/// the notch or in the menu bar) whenever [present] says there is none. So the
/// call is never out of sight: an older macOS, the setting off, Live
/// Activities turned off in System Settings, a dismissed activity and a
/// refused request all end with the shell's own surface instead.
///
/// It mirrors `ios/Runner/CallActivity.swift`: changes are sent one after
/// another, a dismissed activity stays away for the rest of that call, and
/// activities are ended on the way out and any left over on the next launch.
@MainActor
final class MacCallActivity {
  /// Told when the activity went away without the app ending it, or the
  /// person turned Live Activities on or off: the shell renders again.
  var onChange: (() -> Void)?

  /// The running activity, as `Activity<CallActivityAttributes>` — held as
  /// `Any` because that type does not exist before macOS 27.3.
  private var current: Any?

  /// What [current] last showed, so the shell's many renders reach the
  /// activity only when the call really changed.
  private var shown: Any?

  /// The last change sent to the activity: each waits for the one before, so
  /// a quick mute and unmute cannot arrive the wrong way round.
  private var pending: Task<Void, Never>?

  /// Follows [current]'s state, for a dismissal.
  private var watcher: Task<Void, Never>?

  /// Follows whether Live Activities are allowed at all.
  private var enablement: Task<Void, Never>?

  /// The person dismissed this call's activity. It stays away until the next
  /// call; the shell shows the call itself meanwhile.
  private var dismissed = false

  /// Whether an activity is up.
  var isShowing: Bool { current != nil }

  /// Ends what a run that was killed left behind — there is no call behind
  /// it — and starts following whether Live Activities are allowed.
  func start() {
    guard #available(macOS 27.3, *) else { return }
    for activity in Activity<CallActivityAttributes>.activities {
      Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    enablement = Task { [weak self] in
      for await _ in ActivityAuthorizationInfo().activityEnablementUpdates {
        self?.onChange?()
      }
    }
  }

  /// A new call is starting: it is shown whatever happened to the last one's
  /// activity.
  func newCall() {
    dismissed = false
  }

  /// Shows [arguments] — Dart's `CallSessionDescription.toMap()` — as the
  /// activity, starting one or bringing it up to date. Answers whether an
  /// activity is up; when not, the shell shows the call itself.
  func present(_ arguments: [String: Any]) -> Bool {
    guard #available(macOS 27.3, *) else { return false }
    let state = CallActivityAttributes.ContentState(arguments)

    if let activity = current as? Activity<CallActivityAttributes> {
      if activity.activityState == .active {
        if shown as? CallActivityAttributes.ContentState != state {
          shown = state
          let content = ActivityContent(state: state, staleDate: nil)
          let previous = pending
          pending = Task {
            await previous?.value
            await activity.update(content)
          }
        }
        return true
      }
      // Gone without the app ending it: the person dismissed it, or the
      // system ended it after its eight hours.
      forget()
      dismissed = true
    }

    guard !dismissed, ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
    do {
      let activity = try Activity.request(
        attributes: CallActivityAttributes(),
        content: ActivityContent(state: state, staleDate: nil),
        pushType: nil)
      current = activity
      shown = state
      watch(activity)
      return true
    } catch {
      // Refused: the shell shows the call itself.
      return false
    }
  }

  /// Ends the activity, if there is one: the call ended, or is to be shown
  /// at the notch or in the menu bar instead.
  func end() {
    guard #available(macOS 27.3, *) else { return }
    guard let activity = current as? Activity<CallActivityAttributes> else { return }
    forget()
    let previous = pending
    pending = Task {
      await previous?.value
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }

  /// Ends every call activity before the process goes, waiting at most a
  /// second: whatever is still running when the app is gone is ended on the
  /// next launch instead.
  nonisolated static func endAllBeforeExit() {
    guard #available(macOS 27.3, *) else { return }
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      for activity in Activity<CallActivityAttributes>.activities {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      done.signal()
    }
    _ = done.wait(timeout: .now() + 1)
  }

  // ── Following the activity ────────────────────────────────────────────────

  /// Notices [activity] going away without the app ending it — dismissed by
  /// the person, or ended by the system — so the shell can show the call
  /// itself straight away rather than at the next change.
  @available(macOS 27.3, *)
  private func watch(_ activity: Activity<CallActivityAttributes>) {
    watcher?.cancel()
    watcher = Task { [weak self] in
      for await state in activity.activityStateUpdates {
        guard state == .dismissed || state == .ended else { continue }
        guard let self, let current = self.current as? Activity<CallActivityAttributes>,
          current.id == activity.id
        else { return }
        self.forget()
        self.dismissed = true
        self.onChange?()
        return
      }
    }
  }

  private func forget() {
    current = nil
    shown = nil
    watcher?.cancel()
    watcher = nil
  }
}

/// What the app hears from macOS about the Live Activity, through Flutter's
/// app delegate (which keeps `application(_:open:)` and the terminate
/// notification to itself and hands them to delegates like this one):
///
/// * `raindrop://call`, which a click on the activity opens
///   (`apple/RaindropLiveActivity/RaindropLiveActivity.swift`). It names no
///   call — the app knows which it is in — and brings it up in the window.
///   No other link is this one's to take.
/// * Quitting, which ends the call (Dart leaves it on the way out) and so its
///   activity, which would otherwise stay up with nothing behind it.
final class MacCallActivityLifecycle: NSObject, FlutterAppLifecycleDelegate {
  static let shared = MacCallActivityLifecycle()

  func handleOpen(_ urls: [URL]) -> Bool {
    guard urls.contains(where: { $0.scheme == "raindrop" && $0.host == "call" }) else {
      return false
    }
    MainActor.assumeIsolated { RaindropShell.shared.openCall() }
    return true
  }

  func handleWillTerminate(_ notification: Notification) {
    MacCallActivity.endAllBeforeExit()
  }
}
