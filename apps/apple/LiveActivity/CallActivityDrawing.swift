#if os(macOS)
import Dispatch
import notify

/// How the extension tells the app that it draws the call. A Mac takes a Live Activity and calls it active also when it
/// does not know the extension, and then shows nothing at all. They share no App Group, as nobody signs the Mac app, so it
/// is a notification without anything in it.
enum CallActivityDrawing {
    private static let name = "com.raindrop.raindropClient.call-activity-drawn"

    /// Said by the extension.
    static func isDone() { notify_post(name) }

    /// Heard by the app, for as long as it runs.
    @MainActor static func watch(_ heard: @escaping @MainActor @Sendable () -> Void) {
        var token = NOTIFY_TOKEN_INVALID
        notify_register_dispatch(name, &token, .main) { _ in MainActor.assumeIsolated { heard() } }
    }
}
#endif
