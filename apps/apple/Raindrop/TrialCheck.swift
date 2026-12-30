import SwiftUI

#if os(macOS)
private typealias PlatformView = NSView
#else
private typealias PlatformView = UIView
#endif

/// Scrolls up in known steps and reports every message that did not move by exactly that much.
@MainActor
func checkForJumps(count: @escaping () -> Int) async {
    typealias List = TimelineScrollView<TrialMessage, TrialMessageRow>
    try? await Task.sleep(for: .seconds(2))
    #if os(macOS)
    let roots = NSApp.windows.compactMap(\.contentView)
    #else
    let roots = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    #endif
    guard let list = roots.compactMap({ find($0) as List? }).first else { return say("TRIAL no list") }
    say("TRIAL start: \(list.places.count) rows on screen, newest \(list.places.keys.max() ?? 0)")
    let start = Date()
    var (steps, jumps, worst, undrawn, slowest) = (0, 0, CGFloat(0), 0, 0.0)
    while count() < 10_000 || list.visible.maxY < list.length, Date().timeIntervalSince(start) < 45 {
        let before = list.places
        let step = min(400, list.length - list.visible.maxY)
        let began = Date()
        list.move(to: list.visible.minY + step)
        #if os(iOS)
        list.layoutIfNeeded()
        #endif
        // Lets SwiftUI hand over a page that was asked for.
        try? await Task.sleep(for: .milliseconds(1))
        slowest = max(slowest, Date().timeIntervalSince(began))
        let after = list.places
        for (id, y) in before {
            guard let moved = after[id].map({ $0 - y - step }), abs(moved) > 0.5 else { continue }
            jumps += 1
            if abs(moved) > abs(worst) { worst = moved }
        }
        if !list.isDrawn { undrawn += 1 }
        steps += 1
    }
    let took = String(format: "%.1f s, slowest step %.0f ms", Date().timeIntervalSince(start), slowest * 1000)
    say("TRIAL steps \(steps), jumps \(jumps), worst \(worst), not drawn \(undrawn), loaded \(count()), oldest on screen \(list.places.keys.min() ?? 0), \(took)")
}

private func say(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

@MainActor
private func find<Wanted: PlatformView>(_ view: PlatformView) -> Wanted? {
    if let wanted = view as? Wanted { return wanted }
    for child in view.subviews {
        if let wanted: Wanted = find(child) { return wanted }
    }
    return nil
}
