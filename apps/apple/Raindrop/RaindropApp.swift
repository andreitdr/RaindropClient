import SwiftUI

/// What step 1 of the rewrite tries out.
@main
struct RaindropApp: App {
    var body: some Scene {
        WindowGroup {
            TrialTimelineView()
        }
    }
}

extension TrialMessage: Identifiable {}

struct TrialTimelineView: View {
    private let timeline = TrialTimeline()
    @State private var messages: [TrialMessage]

    init() {
        _messages = State(initialValue: timeline.before(id: 10_000))
    }

    var body: some View {
        TimelineList(items: messages, onVisible: visible) {
            TrialMessageRow(message: $0)
        }
        .task {
            if ProcessInfo.processInfo.environment["TRIAL_SCROLL"] != nil {
                await checkForJumps { messages.count }
            }
        }
    }

    private func visible(_ rows: ClosedRange<Int>) {
        guard rows.lowerBound < 25, let first = messages.first, first.id > 0 else { return }
        // Not while the list is being drawn.
        Task {
            guard messages.first?.id == first.id else { return }
            messages.insert(contentsOf: timeline.before(id: first.id), at: 0)
        }
    }
}

struct TrialMessageRow: View {
    let message: TrialMessage

    var body: some View {
        VStack(alignment: .leading) {
            if message.startsGroup {
                Text(message.author).font(.headline).padding(.top, 10)
            }
            Text(message.text).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 1)
    }
}
