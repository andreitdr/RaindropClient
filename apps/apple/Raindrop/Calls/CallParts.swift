import SwiftUI

/// Rings that spread from somebody who speaks: a voice, and nothing else.
struct Ripple<Shape: InsettableShape>: ViewModifier {
    let isActive: Bool
    let reach: CGFloat
    let shape: (CGFloat) -> Shape
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var isCalm

    func body(content: Content) -> some View {
        content.overlay {
            if isActive {
                // Always there meanwhile, so that it is seen at a glance.
                ring(1, 1)
                if !isCalm {
                    TimelineView(.animation) { now in
                        let turn = now.date.timeIntervalSinceReferenceDate / 1.6
                        ZStack {
                            ForEach([0, 0.5], id: \.self) { start in
                                let at = (turn + start).truncatingRemainder(dividingBy: 1)
                                ring(1 + at * reach, (1 - at) * 0.6)
                            }
                        }
                    }
                }
            }
        }
    }

    private func ring(_ out: CGFloat, _ opacity: Double) -> some View {
        shape(out).stroke(colors.online.opacity(opacity), lineWidth: 2).padding(-out).allowsHitTesting(false)
    }
}

extension View {
    /// Around somebody's picture, which is round.
    func ripples(_ isActive: Bool, reach: CGFloat) -> some View {
        modifier(Ripple(isActive: isActive, reach: reach) { _ in Circle() })
    }

    /// Around a tile.
    func ripplesAroundTile(_ isActive: Bool) -> some View {
        modifier(Ripple(isActive: isActive, reach: 6) { RoundedRectangle(cornerRadius: Corner.card + $0) })
    }
}

/// What there is to know about somebody in a call.
struct MarksView: View {
    let marks: [CallMark]
    var size: CGFloat = 13
    var ink: Color?
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.xs) {
            ForEach(marks, id: \.label) { mark in
                Image(systemName: mark.icon.symbol)
                    .font(.system(size: size))
                    .foregroundStyle(mark.isWrong ? colors.error : ink ?? colors.muted)
                    .help(mark.label)
                    .accessibilityLabel(mark.label)
            }
        }
    }
}

/// A button that shows what is on or off, or under way.
struct ToolButton: View {
    let tool: Tool
    var size: CGFloat = 16
    var room: CGFloat?
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    @Environment(\.symbolInk) private var ink

    var body: some View {
        if tool.isBusy {
            ProgressView().controlSize(.small).frame(width: room ?? 32, height: room ?? 32).accessibilityLabel(tool.label)
        } else {
            SymbolButton(symbol: tool.icon.symbol, label: tool.label, size: size, room: room) {
                app.client.pressTool(id: tool.id)
            }
            .environment(\.symbolInk, tool.isWrong ? colors.error : ink)
            .disabled(!tool.enabled)
        }
    }
}

/// At the end of a conversation's head.
struct HeadTools: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 0) { ForEach(app.bars.value.head, id: \.id) { ToolButton(tool: $0) } }
    }
}

/// The call that this device is in, whichever server it is on.
struct CallBarView: View {
    let bar: CallBar
    /// In a narrow window it is one line, with what the person panel has otherwise.
    var tools: [Tool]?
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.s) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Gap.xs) {
                    Text(bar.label).type(.heading).foregroundStyle(ink(bar.tone)).lineLimit(1)
                    Image(systemName: bar.lock.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(ink(bar.lockTone))
                        .help(bar.lockLabel)
                        .accessibilityLabel(bar.lockLabel)
                    if tools != nil { place }
                }
                if tools == nil { place }
            }
            Spacer(minLength: 0)
            ForEach(tools ?? [], id: \.id) { ToolButton(tool: $0, size: 15, room: 34) }
            ToolButton(tool: bar.hangUp, room: 34)
        }
        .padding(.leading, Gap.m)
        .padding(.trailing, Gap.xs)
        .padding(.vertical, tools == nil ? 6 : 2)
        .background(tools == nil ? colors.chat : colors.raised, in: .rect(cornerRadius: tools == nil ? Corner.control : 0))
    }

    private var place: some View {
        Text(bar.place).type(.bodySmall).foregroundStyle(colors.muted).lineLimit(1)
    }

    private func ink(_ tone: CallTone) -> Color {
        switch tone {
        case .good: colors.online
        case .waiting: colors.attention
        case .muted: colors.muted
        }
    }
}

/// Somebody in the call of the channel above, in the channel list.
struct CallerRow: View {
    let caller: CallPerson
    let server: ServerModel
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        Button { server.view.openCaller(id: caller.id) } label: {
            HStack(spacing: Gap.s) {
                AvatarView(avatar: caller.avatar, size: 20).ripples(app.speaks(caller.id), reach: 3)
                Text(caller.name).font(.system(size: 13)).foregroundStyle(colors.muted).lineLimit(1)
                Spacer(minLength: Gap.xs)
                MarksView(marks: caller.marks, size: 11)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!caller.isYou)
        .opacity(caller.isConnected ? 1 : 0.55)
        .padding(.leading, 36)
        .padding(.trailing, Gap.l)
        .accessibilityElement(children: .combine)
    }
}
