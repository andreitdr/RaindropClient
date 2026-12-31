import SwiftUI

/// Anything with a picture in it has sides like 16 to 9.
private let pictureSize = CGSize(width: 240, height: 135)

/// What takes the place of the conversation for a voice channel.
struct VoicePane: View {
    let voice: VoiceModel
    let openMenu: (() -> Void)?
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        let state = voice.state.value
        VStack(spacing: 0) {
            head(state)
            Hairline()
            if let share = state.ownShare { OwnShareView(share: share, press: voice.press) }
            content(state).frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: Gap.xs) {
                ForEach(state.banners, id: \.text) { BannerView(banner: $0, press: voice.press) }
            }
            .padding(.horizontal, Gap.m)
            FootView(foot: state.foot, press: voice.press)
        }
        .foregroundStyle(colors.ink)
    }

    private func head(_ state: VoiceState) -> some View {
        HStack(spacing: Gap.s) {
            if let openMenu { MenuButton(press: openMenu) }
            Image(systemName: PageIcon.speaker.symbol).foregroundStyle(colors.muted)
            // Beside each other where there is room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Gap.m) {
                    title(state.title).fixedSize()
                    counters(state.counters)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title(state.title)
                    counters(state.counters)
                }
            }
            Spacer(minLength: 0)
            ForEach(state.buttons, id: \.id) { button in SymbolButton(button) { voice.press(button.id) } }
        }
        .frame(minHeight: 52)
        .padding(.leading, openMenu == nil ? Gap.l : 0)
        .padding(.trailing, Gap.xs)
    }

    private func title(_ title: String) -> some View {
        Text(title).place(.title).lineLimit(1).accessibilityAddTraits(.isHeader)
    }

    private func counters(_ counters: [VoiceCounter]) -> some View {
        HStack(spacing: 10) {
            ForEach(counters, id: \.label) { counter in
                HStack(spacing: Gap.xs) {
                    if let icon = counter.icon { Image(systemName: icon.symbol).font(.system(size: 11)) }
                    Text(counter.text).type(.bodySmall).monospacedDigit().fixedSize()
                }
                .foregroundStyle(colors.muted)
                .help(counter.label)
                .accessibilityElement()
                .accessibilityLabel(counter.label)
                .accessibilityValue(counter.text)
            }
        }
    }

    @ViewBuilder private func content(_ state: VoiceState) -> some View {
        if let nobody = state.nobody {
            Text(nobody).type(.body).foregroundStyle(colors.muted)
        } else if let stage = state.stage {
            VStack(spacing: 0) {
                StageView(stage: stage, voice: voice, isCovered: app.fullShare != nil)
                    .padding(EdgeInsets(top: Gap.l, leading: Gap.l, bottom: Gap.s, trailing: Gap.l))
                ScrollView(.horizontal) {
                    HStack(spacing: Gap.m) {
                        ForEach(state.others, id: \.member) { SmallShareView(share: $0, press: voice.press) }
                        people(state)
                    }
                    .padding(EdgeInsets(top: 8, leading: Gap.l, bottom: Gap.m, trailing: Gap.l))
                }
                .frame(height: 176)
            }
        } else {
            ScrollView {
                CenteredRows(spacing: Gap.l) { people(state) }.padding(Gap.xl).frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private func people(_ state: VoiceState) -> some View {
        ForEach(state.cards, id: \.member) { CardView(card: $0, press: voice.press) }
        ForEach(state.tiles, id: \.person.id) { TileView(tile: $0, voice: voice) }
    }
}

/// Rows of whatever fits beside each other, each in the middle.
private struct CenteredRows: Layout {
    let spacing: CGFloat

    private struct Row {
        var places: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].places.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            let last = rows.count - 1
            rows[last].width += size.width + (rows[last].places.isEmpty ? 0 : spacing)
            rows[last].height = max(rows[last].height, size.height)
            rows[last].places.append((index, size))
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity, rows = rows(width, subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(rows.count - 1)
        return CGSize(width: width.isFinite ? width : rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.midX - row.width / 2
            for (index, size) in row.places {
                let place = CGPoint(x: x, y: y + (row.height - size.height) / 2)
                subviews[index].place(at: place, proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}

// MARK: People

private struct TileView: View {
    let tile: VoiceTile
    let voice: VoiceModel
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors

    var body: some View {
        let person = tile.person, isSpeaking = app.speaks(person.id)
        switch tile.look {
        case .avatar:
            opens {
                VStack(spacing: 14) {
                    AvatarView(avatar: person.avatar, size: 64).ripples(isSpeaking, reach: 12)
                    VStack(spacing: Gap.xs) {
                        Text(tile.name).type(.titleSmall).lineLimit(1)
                        MarksView(marks: person.marks).frame(height: 18)
                    }
                }
                .padding(EdgeInsets(top: 20, leading: Gap.m, bottom: Gap.m, trailing: Gap.m))
                .frame(width: 156)
                .background(colors.raised, in: .rect(cornerRadius: Corner.card))
            }
            .opacity(person.isConnected ? 1 : 0.55)
        case let .camera(feed, isMirrored):
            opens {
                FeedView(feed: feed, isMirrored: isMirrored)
                    .frame(width: pictureSize.width, height: pictureSize.height)
                    .background(colors.raised)
                    .overlay(alignment: .bottom) {
                        HStack {
                            Text(tile.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Spacer(minLength: Gap.xs)
                            MarksView(marks: person.marks, size: 12, ink: .white)
                        }
                        .foregroundStyle(.white)
                        .padding(EdgeInsets(top: 14, leading: Gap.s, bottom: 6, trailing: Gap.s))
                        .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .bottom, endPoint: .top))
                    }
                    .clipShape(.rect(cornerRadius: Corner.card))
                    .ripplesAroundTile(isSpeaking)
            }
        case let .hidden(icon, text, isWrong, button):
            Placeholder(icon: icon, title: tile.name, text: text, isWrong: isWrong) {
                if let button {
                    PageButtonView(button: button, isBusy: false, fills: false) { voice.press(button.id) }
                }
            }
        }
    }

    /// Everybody but the person themselves has a menu.
    private func opens(@ViewBuilder _ content: () -> some View) -> some View {
        let person = tile.person
        return Button { voice.view.openCaller(member: person.id) } label: { content().contentShape(.rect) }
            .buttonStyle(.plain)
            .allowsHitTesting(!person.isYou)
            .accessibilityElement(children: .combine)
            .accessibilityValue(app.speaks(person.id) ? "speaking" : "")
    }
}

/// Something that is not shown, and why.
private struct Placeholder<Foot: View>: View {
    let icon: PageIcon
    let title: String
    let text: String?
    let isWrong: Bool
    @ViewBuilder let foot: Foot
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon.symbol).font(.system(size: 20)).foregroundStyle(isWrong ? colors.error : colors.muted)
            Text(title).type(.bodySmall).lineLimit(2)
            if let text { Text(text).type(.labelSmall).foregroundStyle(isWrong ? colors.error : colors.muted) }
            foot
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.8)
        .padding(Gap.m)
        .frame(width: pictureSize.width, height: pictureSize.height)
        .background(colors.raised, in: .rect(cornerRadius: Corner.card))
    }
}

// MARK: Shares

private struct CardView: View {
    let card: ShareCard
    let press: (String) -> Void

    var body: some View {
        Placeholder(icon: card.icon, title: card.text, text: card.problem, isWrong: card.problem != nil) {
            if card.isStarting {
                HStack(spacing: Gap.s) {
                    ProgressView().controlSize(.small)
                    Text("Starting…").type(.labelSmall)
                    if let button = card.button { SymbolButton(button, size: 12, room: 28) { press(button.id) } }
                }
            } else if let button = card.button {
                PageButtonView(button: button, isBusy: false, fills: false) { press(button.id) }
            }
        }
    }
}

/// The share that is looked at, large and whole, with what can be done about it.
private struct StageView: View {
    let stage: StageShare
    let voice: VoiceModel
    /// It is drawn as large as the window meanwhile.
    let isCovered: Bool
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: Gap.s) {
            ZStack {
                Color.black
                if !isCovered { FeedView(feed: stage.feed, fills: false) }
            }
            .clipShape(.rect(cornerRadius: Corner.control))
            .accessibilityElement()
            .accessibilityLabel(stage.text)
            HStack(spacing: Gap.xs) {
                Image(systemName: PageIcon.shareScreen.symbol).foregroundStyle(colors.muted)
                Text(stage.text).type(.body).lineLimit(1)
                Spacer(minLength: 0)
                if let volume = stage.volume {
                    Image(systemName: volume.icon.symbol).foregroundStyle(colors.muted).help(volume.label)
                    Slider(
                        value: Binding { volume.value } set: { voice.setVolume(of: stage.member, to: $0) },
                        in: 0 ... volume.most
                    )
                    .frame(minWidth: 60, maxWidth: 140)
                    .accessibilityLabel(volume.label)
                    .accessibilityValue(volume.shown)
                }
                Menu {
                    MenuItems(items: stage.quality) { voice.view.pick(member: stage.member, item: $0) }
                } label: {
                    Image(systemName: stage.qualityIcon.symbol).foregroundStyle(colors.muted).frame(width: 32, height: 32)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help(stage.qualityLabel)
                .accessibilityLabel(stage.qualityLabel)
                ForEach(stage.buttons, id: \.id) { button in SymbolButton(button) { voice.press(button.id) } }
            }
        }
    }
}

private struct SmallShareView: View {
    let share: SmallShare
    let press: (String) -> Void

    var body: some View {
        Button { press("front \(share.member)") } label: {
            VStack(spacing: Gap.xs) {
                FeedView(feed: share.feed, fills: false)
                    .frame(width: pictureSize.width, height: pictureSize.height)
                    .background(.black)
                    .clipShape(.rect(cornerRadius: Corner.control))
                Text(share.name).type(.bodySmall).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// What the person shares themselves, and what really goes out of it.
private struct OwnShareView: View {
    let share: OwnShare
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.s) {
            HStack(spacing: Gap.s) {
                Image(systemName: PageIcon.shareScreen.symbol).foregroundStyle(colors.online)
                VStack(alignment: .leading, spacing: 0) {
                    Text(share.text).type(.body).lineLimit(1)
                    Text(share.detail).type(.bodySmall).foregroundStyle(colors.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                ForEach([share.quality, share.fold], id: \.id) { button in SymbolButton(button) { press(button.id) } }
                PageButtonView(button: share.stop, isBusy: false, fills: false) { press(share.stop.id) }
            }
            if let feed = share.feed {
                FeedView(feed: feed, fills: false)
                    .frame(width: pictureSize.width, height: pictureSize.height)
                    .background(.black)
                    .clipShape(.rect(cornerRadius: Corner.control))
                    .accessibilityHidden(true)
            }
        }
        .padding(EdgeInsets(top: Gap.s, leading: Gap.l, bottom: Gap.s, trailing: Gap.s))
        .background(colors.raised)
    }
}

/// Somebody's screen over the whole window.
struct FullShareView: View {
    let share: FullShare
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black
            if let feed = share.feed {
                FeedView(feed: feed, fills: false).accessibilityElement().accessibilityLabel(share.text)
            } else {
                Text(share.text).type(.body).foregroundStyle(.white.opacity(0.7))
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: PageIcon.close.symbol, action: close)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.4), in: .circle)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
                .padding(Gap.m)
        }
        .statusBarGone()
    }
}

private extension View {
    func statusBarGone() -> some View {
        #if os(iOS)
        statusBarHidden()
        #else
        self
        #endif
    }
}

// MARK: Below

private struct BannerView: View {
    let banner: VoiceBanner
    let press: (String) -> Void
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.s) {
            Text(banner.text).type(.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button = banner.button { SymbolButton(button, size: 13, room: 28) { press(button.id) } }
        }
        .padding(EdgeInsets(top: Gap.s, leading: Gap.l, bottom: Gap.s, trailing: Gap.s))
        .background(colors.errorTint, in: .rect(cornerRadius: Corner.control))
    }
}

/// The way in, or what to do in the call.
private struct FootView: View {
    let foot: VoiceFoot
    let press: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.colors) private var colors
    @State private var width: CGFloat = 600

    var body: some View {
        VStack(spacing: Gap.s) {
            switch foot {
            case let .join(text, button, isBusy, problem):
                if let text { Text(text).type(.bodySmall) }
                PageButtonView(button: button, isBusy: isBusy, fills: false) { press(button.id) }
                if let problem { Text(problem).type(.bodySmall).foregroundStyle(colors.muted) }
            case let .inCall(isWaiting, tools, leave):
                HStack(spacing: Gap.xs) {
                    if isWaiting { ProgressView().controlSize(.small).padding(.horizontal, Gap.xs) }
                    ForEach(tools, id: \.id) { ToolButton(tool: $0, size: 19, room: 42) }
                    hangUp(leave)
                }
                .padding(6)
                .background(colors.raised, in: .rect(cornerRadius: Corner.card))
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: Gap.s, leading: Gap.l, bottom: Gap.l, trailing: Gap.l))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func hangUp(_ leave: Tool) -> some View {
        Button { app.client.pressTool(id: leave.id) } label: {
            HStack(spacing: Gap.s) {
                Image(systemName: leave.icon.symbol)
                // The symbol says enough where there is little room.
                if width >= 460 { Text(leave.label).type(.label) }
            }
            .foregroundStyle(colors.onError)
            .padding(.horizontal, Gap.l)
            .frame(height: 42)
            .background(colors.error, in: .rect(cornerRadius: Corner.control))
        }
        .buttonStyle(.plain)
        .help(leave.label)
        .accessibilityLabel(leave.label)
        .padding(.leading, Gap.s)
    }
}
