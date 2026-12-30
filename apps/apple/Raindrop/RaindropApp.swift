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

struct TrialTimelineView: View {
    private let timeline = TrialTimeline()
    @State private var messages: [TrialMessage]
    @State private var top: UInt32?

    init() {
        _messages = State(initialValue: timeline.before(id: 10_000))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(messages, id: \.id) { message in
                    TrialMessageRow(message: message)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition(id: $top, anchor: .top)
        .onChange(of: top) {
            guard let top, let first = messages.first, top < first.id + 15, first.id > 0 else { return }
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
            Text(message.text)
        }
    }
}
