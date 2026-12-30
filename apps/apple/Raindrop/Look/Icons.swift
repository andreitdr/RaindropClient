import SwiftUI

extension PageIcon {
    /// Its name among the system's own symbols.
    var symbol: String {
        switch self {
        case .account: "at"
        case .add: "plus"
        case .back: "chevron.backward"
        case .camera: "camera"
        case .check: "checklist"
        case .code: "rectangle.and.pencil.and.ellipsis"
        case .computer: "desktopcomputer"
        case .copy: "doc.on.doc"
        case .devices: "laptopcomputer.and.iphone"
        case .error: "exclamationmark.circle"
        case .key: "key"
        case .keyOff: "key.slash"
        case .layout: "rectangle.3.group"
        case .leave: "rectangle.portrait.and.arrow.right"
        case .lock: "lock"
        case .markRead: "checkmark.circle"
        case .mute: "bell.slash"
        case .pair: "link.badge.plus"
        case .palette: "paintpalette"
        case .phone: "iphone"
        case .remove: "minus.circle"
        case .save: "square.and.arrow.down"
        case .scan: "qrcode.viewfinder"
        case .server: "server.rack"
        case .settings: "gearshape"
        case .shield: "shield"
        case .speech: "text.bubble"
        case .unlocked: "lock.open"
        case .unmute: "bell"
        case .voice: "mic"
        case .warning: "exclamationmark.triangle"
        }
    }
}

/// The entries of a menu, for the system to draw.
struct MenuItems: View {
    let items: [MenuItem]
    let pick: (String) -> Void

    var body: some View {
        ForEach(items, id: \.id) { item in
            if item.apart { Divider() }
            Button(role: item.danger ? .destructive : nil) {
                pick(item.id)
            } label: {
                Label(item.label, systemImage: item.icon.symbol)
            }
            .disabled(!item.enabled)
        }
    }
}
