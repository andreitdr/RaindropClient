#if os(iOS)
import Foundation

/// How the broadcast extension hands the pictures of the screen to the app. Everything outside of the app is only ever
/// given to that extension, which has no part in the call: the app encrypts and sends.
enum BroadcastLink {
    static let started = "com.raindrop.broadcast.started"
    static let stopped = "com.raindrop.broadcast.stopped"
    /// The app cannot stop a broadcast, only ask.
    static let stopRequested = "com.raindrop.broadcast.stop"

    /// The socket's place in the folder that both have. The app opens it.
    static var address: sockaddr_un? {
        let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.raindrop.raindropClient"
        )
        guard let path = group?.appending(path: "screen").path else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < room else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { place in
            place.copyBytes(from: path.utf8)
            place[path.utf8.count] = 0
        }
        return address
    }

    /// Comes before each picture, a JPEG: how long it is, and which way up it has to be seen.
    struct Head {
        static let length = 8
        /// More than any screen's picture has.
        static let most = 16 * 1024 * 1024

        let count: UInt32
        let orientation: UInt32

        var bytes: Data {
            withUnsafeBytes(of: (count.littleEndian, orientation.littleEndian)) { Data($0) }
        }

        init(count: Int, orientation: UInt32) {
            self.count = UInt32(count)
            self.orientation = orientation
        }

        init?(_ bytes: Data) {
            guard bytes.count == Self.length else { return nil }
            func number(_ from: Int) -> UInt32 {
                bytes.dropFirst(from).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
            }
            count = number(0)
            orientation = number(4)
            if count == 0 || count > Self.most { return nil }
        }
    }

    // MARK: Words between the two, which carry nothing but their name

    static func post(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }

    /// Hears one of them until it is let go.
    final class Hearing: Sendable {
        private let heard: @Sendable () -> Void

        init(_ name: String, _ heard: @escaping @Sendable () -> Void) {
            self.heard = heard
            let me = Unmanaged.passUnretained(self).toOpaque()
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), me, { _, me, _, _, _ in
                if let me { Unmanaged<Hearing>.fromOpaque(me).takeUnretainedValue().heard() }
            }, name as CFString, nil, .deliverImmediately)
        }

        deinit {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque())
        }
    }
}

extension sockaddr_un {
    /// Calls something that wants any kind of address with this one.
    mutating func with(_ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: &self) { address in
            address.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                use($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
#endif
