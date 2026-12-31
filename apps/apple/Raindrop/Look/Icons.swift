import SwiftUI

extension PageIcon {
    /// Its name among the system's own symbols.
    var symbol: String {
        switch self {
        case .account: "at"
        case .add: "plus"
        case .addMember: "person.badge.plus"
        case .archive: "doc.zipper"
        case .attach: "paperclip"
        case .back: "chevron.backward"
        case .block: "nosign"
        case .blur: "camera.filters"
        case .call: "phone.fill"
        case .camera: "camera"
        case .channel: "number"
        case .check: "checklist"
        case .close: "xmark"
        case .cloud: "icloud"
        case .code: "rectangle.and.pencil.and.ellipsis"
        case .computer: "desktopcomputer"
        case .copy: "doc.on.doc"
        case .dark: "moon"
        case .dataSaver: "leaf"
        case .delete: "trash"
        case .devices: "laptopcomputer.and.iphone"
        case .direct: "at"
        case .document: "doc.text"
        case .done: "checkmark"
        case .down: "arrow.down"
        case .earpiece: "ear"
        case .edit: "pencil"
        case .error: "exclamationmark.circle"
        case .file: "doc"
        case .flag: "flag"
        case .fold: "chevron.up"
        case .folder: "folder"
        case .fullView: "arrow.up.left.and.arrow.down.right"
        case .hangUp: "phone.down.fill"
        case .headset: "headphones"
        case .headsetOff: headphonesOff
        case .hidden: "eye.slash"
        case .image: "photo"
        case .info: "info.circle"
        case .key: "key"
        case .keyOff: "key.slash"
        case .layout: "rectangle.3.group"
        case .leave: "rectangle.portrait.and.arrow.right"
        case .light: "sun.max"
        case .lock: "lock"
        case .lockWaiting: "lock.badge.clock"
        case .lostDevice: "iphone.slash"
        case .markRead: "checkmark.circle"
        case .members: "person.2"
        case .movie: "film"
        case .mute: "bell.slash"
        case .newFolder: "folder.badge.plus"
        case .newest: "arrow.down.to.line"
        case .owner: "crown"
        case .pair: "link.badge.plus"
        case .palette: "paintpalette"
        case .pause: "pause.fill"
        case .pdf: "doc.richtext"
        case .phone: "iphone"
        case .pin: "pin"
        case .pinned: "pin.fill"
        case .play: "play.fill"
        case .quality: "4k.tv"
        case .react: "face.smiling"
        case .remove: "minus.circle"
        case .renew: "arrow.triangle.2.circlepath"
        case .reply: "arrowshape.turn.up.left"
        case .save: "square.and.arrow.down"
        case .scan: "qrcode.viewfinder"
        case .search: "magnifyingglass"
        case .send: "paperplane.fill"
        case .server: "server.rack"
        case .settings: "gearshape"
        case .shareScreen: "rectangle.inset.filled.and.person.filled"
        case .shield: "shield"
        case .shown: "eye"
        case .silenced: "person.crop.circle.badge.xmark"
        case .slides: "rectangle.on.rectangle"
        case .sound: "waveform"
        case .soundOff: "speaker.slash"
        case .speaker: "speaker.wave.2"
        case .speech: "text.bubble"
        case .stopSharing: "rectangle.on.rectangle.slash"
        case .table: "tablecells"
        case .timer: "timer"
        case .topic: "text.alignleft"
        case .tune: "slider.horizontal.3"
        case .unfold: "chevron.down"
        case .unknown: "questionmark.circle"
        case .unlocked: "lock.open"
        case .unmute: "bell"
        case .untrusted: "xmark.shield"
        case .up: "arrow.up"
        case .video: "video"
        case .videoOff: "video.slash"
        case .voice: "mic"
        case .voiceOff: "mic.slash"
        case .warning: "exclamationmark.triangle"
        case .window: "macwindow"
        }
    }
}

/// The one that is crossed out came a year after the other.
private var headphonesOff: String {
    if #available(iOS 18, macOS 15, *) { "headphones.slash" } else { "speaker.slash" }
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
                Label {
                    Text(item.label)
                    if let detail = item.detail { Text(detail) }
                } icon: {
                    Image(systemName: item.chosen ? PageIcon.done.symbol : item.icon.symbol)
                }
            }
            .disabled(!item.enabled)
        }
    }
}
