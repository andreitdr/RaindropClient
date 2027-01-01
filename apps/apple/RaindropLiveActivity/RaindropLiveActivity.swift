import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RaindropLiveActivityBundle: WidgetBundle {
    var body: some Widget { CallLiveActivity() }
}

/// Draws the call that this device is in, wherever the system puts it.
private struct CallLiveActivity: Widget {
    /// What is in the island keeps away from its corners, which curve in tightly.
    private static let inset: CGFloat = 12
    /// What a tap opens. It names no call, as the app knows which one it is in.
    private static let open = URL(string: "raindrop://call")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CallActivityAttributes.self) { context in
            CallCard(state: context.state)
                .padding(16)
                .activityBackgroundTint(.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
                .foregroundStyle(.white)
                .widgetURL(Self.open)
        } dynamicIsland: { context in
            #if os(macOS)
            // A Mac without an island has its pill in the menu bar from here too.
            CallActivityDrawing.isDone()
            #endif
            return DynamicIsland {
                #if os(macOS)
                DynamicIslandExpandedRegion(.bottom) {
                    CallCard(state: context.state, spacing: 10).padding(.horizontal, Self.inset).padding(.vertical, 6)
                }
                #else
                DynamicIslandExpandedRegion(.leading) {
                    CallMicrophone(state: context.state).font(.title2).padding(.leading, Self.inset).padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CallTimer(state: context.state)
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: 90, alignment: .trailing)
                        .padding(.trailing, Self.inset)
                        .padding(.top, 6)
                }
                // Not in the middle, where the name would begin half way across, and the buttons below it at the edge.
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        CallSummary(state: context.state)
                        CallControls(state: context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.inset)
                    .padding(.bottom, 4)
                }
                #endif
            } compactLeading: {
                CallMicrophone(state: context.state)
            } compactTrailing: {
                // A running clock would take as much room as its longest time.
                CallTimer(state: context.state).font(.caption.weight(.semibold)).frame(maxWidth: 44)
            } minimal: {
                CallMicrophone(state: context.state)
            }
            .keylineTint(.green)
            .widgetURL(Self.open)
        }
    }
}
