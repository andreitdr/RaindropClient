import SwiftUI

extension PageIcon {
    /// Its name among the system's own symbols.
    var symbol: String {
        switch self {
        case .add: "plus"
        case .back: "chevron.backward"
        case .camera: "camera"
        case .copy: "doc.on.doc"
        case .devices: "laptopcomputer.and.iphone"
        case .layout: "rectangle.3.group"
        case .leave: "rectangle.portrait.and.arrow.right"
        case .markRead: "checkmark.circle"
        case .mute: "bell.slash"
        case .palette: "paintpalette"
        case .remove: "minus.circle"
        case .save: "square.and.arrow.down"
        case .scan: "qrcode.viewfinder"
        case .server: "server.rack"
        case .settings: "gearshape"
        case .speech: "text.bubble"
        case .unmute: "bell"
        case .voice: "mic"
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
