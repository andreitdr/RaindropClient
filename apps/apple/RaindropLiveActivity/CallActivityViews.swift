import AppIntents
import SwiftUI

typealias CallState = CallActivityAttributes.ContentState

/// Whether the others hear the person: green when they do.
struct CallMicrophone: View {
    let state: CallState

    var body: some View {
        Image(systemName: state.microphone).foregroundStyle(state.isHeard && !state.isDeafened ? .green : .red)
    }
}

/// How long the call has lasted, which the system keeps current, or what happens instead.
struct CallTimer: View {
    let state: CallState

    var body: some View {
        if state.isReconnecting {
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.orange)
        } else if let since = state.since {
            Text(timerInterval: since ... Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text("0:00").monospacedDigit()
        }
    }
}

struct CallSummary: View {
    let state: CallState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.isReconnecting ? "Reconnecting…" : state.title).font(.headline).lineLimit(1)
            HStack(spacing: 6) {
                if !state.place.isEmpty { Text(state.place).lineLimit(1) }
                if state.people > 0 { Label("\(state.people)", systemImage: "person.2.fill") }
                if state.isSharing { Image(systemName: "rectangle.on.rectangle") }
                if state.hasCamera { Image(systemName: "video.fill") }
                if state.isEncrypted { Image(systemName: "lock.fill") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

struct CallControls: View {
    let state: CallState

    var body: some View {
        HStack(spacing: 12) {
            Button(intent: ToggleMuteCallIntent()) {
                face(state.isHeard ? "mic.fill" : "mic.slash.fill", isAlarming: !state.isHeard)
            }
            .accessibilityLabel(state.isHeard ? "Mute" : "Unmute")
            Button(intent: ToggleDeafenCallIntent()) {
                face(state.isDeafened ? "speaker.slash.fill" : "speaker.wave.2.fill", isAlarming: state.isDeafened)
            }
            .accessibilityLabel(state.isDeafened ? "Undeafen" : "Deafen")
            Spacer(minLength: 0)
            Button(intent: LeaveCallIntent()) { face("phone.down.fill", isAlarming: true) }.accessibilityLabel("Leave call")
        }
        .buttonStyle(.plain)
    }

    private func face(_ symbol: String, isAlarming: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(isAlarming ? .red : .gray.opacity(0.35), in: .circle)
    }
}

/// All of it: on the Lock Screen, and in a Mac's island, which is wide enough.
struct CallCard: View {
    let state: CallState
    var spacing: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack(spacing: spacing) {
                CallMicrophone(state: state).font(.title2).frame(width: 32)
                CallSummary(state: state)
                Spacer(minLength: 8)
                CallTimer(state: state).font(.title3.weight(.semibold)).frame(maxWidth: 90, alignment: .trailing)
            }
            CallControls(state: state)
        }
    }
}
