import ActivityKit
import Foundation

/// The call, as its Live Activity has it: in the Dynamic Island, on the Lock Screen, and in the menu bar of a Mac without
/// an island. The app starts, changes and ends it, and an extension draws it, so this belongs to both.
@available(macOS 27.3, *)
struct CallActivityAttributes: ActivityAttributes {
    /// Nothing in it ticks: the system counts from when the call began.
    struct ContentState: Codable, Hashable {
        /// Its channel, unless the app is locked.
        var title: String
        /// The server's name, or nothing.
        var place: String
        var since: Date?
        var isHeard: Bool
        var isDeafened: Bool
        var isReconnecting: Bool
        var people: Int
        var isSharing: Bool
        var hasCamera: Bool
        var isEncrypted: Bool

        var microphone: String { isDeafened ? "speaker.slash.fill" : isHeard ? "mic.fill" : "mic.slash.fill" }
    }
}
