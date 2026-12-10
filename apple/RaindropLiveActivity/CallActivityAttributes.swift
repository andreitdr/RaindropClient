import ActivityKit
import Foundation

/// The call, as its Live Activity carries it — the Dynamic Island, the Lock
/// Screen on every iPhone, and the menu bar on a Mac without an island.
///
/// Shared by iOS and macOS (`apple/RaindropLiveActivity/`), and compiled into
/// both each app, which starts, updates and ends the activity
/// (`ios/Runner/CallActivity.swift`, `macos/Runner/MacCallActivity.swift`),
/// and each widget extension, which draws it (`RaindropLiveActivity.swift`). It mirrors Dart's `CallSessionDescription`
/// (`lib/core/voice/call_session_host.dart`), less what the surface does not
/// show. Nothing in it ticks: the timer is drawn by the system from
/// `connectedAt`, so the activity is only updated when the call changes.
@available(iOS 16.1, macOS 27.3, *)
struct CallActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// "In <channel>", or "In a voice call" while the app is locked.
    var title: String

    /// The server's name; empty while the app is locked.
    var body: String

    /// When the call first connected, kept across a rejoin.
    var connectedAt: Date?

    /// Whether anybody can hear this member.
    var micOn: Bool
    var deafened: Bool
    var reconnecting: Bool
    var participants: Int
    var sharingScreen: Bool
    var cameraOn: Bool
    var encrypted: Bool

    /// The app is locked: [title] and [body] are already generic, and nothing
    /// that names anybody may be drawn — this is the Lock Screen.
    var concealed: Bool

    /// The SF Symbol for whether this member is heard: the strongest of
    /// deafened, muted and talking.
    var microphoneSymbol: String {
      if deafened { return "speaker.slash.fill" }
      return micOn ? "mic.fill" : "mic.slash.fill"
    }
  }
}

@available(iOS 16.1, macOS 27.3, *)
extension CallActivityAttributes.ContentState {
  /// Reads Dart's `CallSessionDescription.toMap()` leniently: a key this build
  /// does not know is ignored, and a missing one reads as the quiet default.
  init(_ map: [String: Any]) {
    title = map["title"] as? String ?? "In a voice call"
    body = map["body"] as? String ?? ""
    if let milliseconds = map["connectedAt"] as? NSNumber {
      connectedAt = Date(timeIntervalSince1970: milliseconds.doubleValue / 1000)
    } else {
      connectedAt = nil
    }
    micOn = map["micOn"] as? Bool ?? true
    deafened = map["deafened"] as? Bool ?? false
    reconnecting = map["reconnecting"] as? Bool ?? false
    participants = (map["participants"] as? NSNumber)?.intValue ?? 0
    sharingScreen = map["sharingScreen"] as? Bool ?? false
    cameraOn = map["cameraOn"] as? Bool ?? false
    encrypted = map["encrypted"] as? Bool ?? false
    concealed = map["concealed"] as? Bool ?? false
  }
}
