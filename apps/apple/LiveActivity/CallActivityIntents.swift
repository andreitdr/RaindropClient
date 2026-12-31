import AppIntents

/// What the buttons of the Live Activity do. The system runs them in the app, whichever process drew them. An extension
/// only names them.
enum CallActivityRelay {
    /// Presses one of the core's buttons. Set by the app.
    @MainActor static var press: ((String) -> Void)?
}

@available(macOS 27.3, *)
struct ToggleMuteCallIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mute or Unmute"

    func perform() async throws -> some IntentResult {
        await MainActor.run { CallActivityRelay.press?("voice.mute") }
        return .result()
    }
}

@available(macOS 27.3, *)
struct ToggleDeafenCallIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Deafen or Undeafen"

    func perform() async throws -> some IntentResult {
        await MainActor.run { CallActivityRelay.press?("voice.deafen") }
        return .result()
    }
}

@available(macOS 27.3, *)
struct LeaveCallIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Leave Call"

    func perform() async throws -> some IntentResult {
        await MainActor.run { CallActivityRelay.press?("leave") }
        return .result()
    }
}
