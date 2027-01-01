import SwiftUI

/// Everybody on the server, those who are there first.
struct MembersView: View {
    let server: ServerModel
    @Environment(\.colors) private var colors

    var body: some View {
        list.frame(maxWidth: .infinity, maxHeight: .infinity).background(colors.sidebar).foregroundStyle(colors.ink)
    }

    @ViewBuilder private var list: some View {
        switch server.members.value {
        case .waiting:
            ProgressView()
        case let .failed(text, button):
            VStack(alignment: .leading, spacing: Gap.s) {
                Text(text).type(.bodySmall).foregroundStyle(colors.error)
                PageButtonView(button: button, isBusy: false, fills: false) { server.view.press(button: button.id) }
            }
            .padding(Gap.l)
        case let .members(groups):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups, id: \.title) { group in
                        HStack(spacing: 6) {
                            Text(group.title).type(.heading)
                            Text("\(group.count)").type(.bodySmall)
                        }
                        .foregroundStyle(colors.muted)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        .padding(EdgeInsets(top: Gap.l, leading: Gap.l, bottom: 6, trailing: Gap.l))
                        ForEach(group.members, id: \.id) { member in
                            MemberLine(member: member) { server.view.openMember(id: member.id) }
                                // Another one in each group: the lazy stack otherwise moves the line of somebody who comes or
                                // goes as it was drawn last, and they stay grey among those who are online.
                                .id("\(group.title)/\(member.id)")
                        }
                    }
                }
                .padding(.bottom, Gap.m)
            }
        }
    }
}

private struct MemberLine: View {
    let member: MemberRow
    let open: () -> Void
    @Environment(\.colors) private var colors
    @State private var isUnderPointer = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corner.control)
        Button(action: open) {
            HStack(spacing: 10) {
                PresentAvatar(avatar: member.avatar, isOnline: member.isOnline)
                Text(member.name).type(.label).foregroundStyle(member.isOnline ? colors.ink : colors.muted).lineLimit(1)
                Spacer(minLength: 0)
                if member.isYou { Text("you").type(.labelSmall).foregroundStyle(colors.muted) }
            }
            .padding(.horizontal, Gap.s)
            .padding(.vertical, 5)
            .background(colors.ink.opacity(isUnderPointer ? 0.05 : 0), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityValue(member.isOnline ? "Online" : "Offline")
        .onHover { isUnderPointer = $0 }
        .padding(.horizontal, Gap.s)
    }
}
