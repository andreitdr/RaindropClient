#if os(iOS)
import CryptoKit
import Foundation
import Security

/// What a server says in a push, `raindrop.v1.PushPayload` in its JSON form. Neither Apple nor the push gateway can read
/// it, and what was written is not in it.
struct Push: Decodable {
    struct Said: Decodable {
        let channelId: String
        let channelName: String?
        let messageId: String?
        let authorName: String?
        let direct: Bool?
    }

    struct Cleared: Decodable { let channelId: String }

    /// The server, by this app's own id for it.
    let tag: String
    let message: Said?
    let clear: Cleared?
}

/// What each server's pushes are encrypted with. It is kept where the app and its notification extension both find it,
/// while the phone is locked too.
enum PushKeys {
    private static func item(_ server: String?) -> [CFString: Any] {
        var item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.raindrop.pushes",
            kSecAttrAccessGroup: "group.com.raindrop.raindropClient",
        ]
        if let server { item[kSecAttrAccount] = server }
        return item
    }

    /// `name` is what the server is called here, which a push does not say.
    static func keep(_ key: Data, of server: String, name: String) -> OSStatus {
        forget(server)
        let kept = item(server).merging([
            kSecAttrLabel: name,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData: key,
        ]) { $1 }
        return SecItemAdd(kept as CFDictionary, nil)
    }

    static func forget(_ server: String) { SecItemDelete(item(server) as CFDictionary) }

    /// Opens what a server sealed. Only one of the keys does, and with it comes the server's name.
    static func open(_ sealed: String) -> (push: Push, serverName: String)? {
        guard let data = Data(base64Encoded: sealed), let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        let all: [CFString: Any] = [kSecMatchLimit: kSecMatchLimitAll, kSecReturnData: true, kSecReturnAttributes: true]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item(nil).merging(all) { $1 } as CFDictionary, &found)
        guard status == errSecSuccess, let kept = found as? [[String: Any]] else { return nil }
        for one in kept {
            guard let key = one[kSecValueData as String] as? Data,
                  let opened = try? AES.GCM.open(box, using: SymmetricKey(data: key)),
                  let push = try? JSONDecoder().decode(Push.self, from: opened)
            else { continue }
            return (push, one[kSecAttrLabel as String] as? String ?? "Raindrop")
        }
        return nil
    }
}
#endif
