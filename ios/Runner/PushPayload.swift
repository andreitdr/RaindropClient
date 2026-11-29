import CryptoKit
import Foundation
import Security

/// What the app and its notification service extension share about pushes:
/// each server's push key — in the keychain, in the App Group's access group,
/// so the extension can read it with the app closed and the phone locked — and
/// the server's name, and how to open a push's payload with them.
///
/// A push's `rd` is a Raindrop server's sealed `raindrop.v1.PushPayload`:
/// AES-256-GCM under one server's key, as nonce (12) ‖ ciphertext ‖ tag (16),
/// over the payload's proto3 JSON. Apple and the gateway see none of it.
enum PushKeys {
  static let group = "group.com.raindrop.raindropClient"
  private static let service = "com.raindrop.raindropClient.push"

  private static var names: UserDefaults? { UserDefaults(suiteName: group) }

  static func set(serverTag: String, key: Data, serverName: String) {
    remove(serverTag: serverTag)
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: serverTag,
      kSecAttrAccessGroup as String: group,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
      kSecValueData as String: key,
    ]
    SecItemAdd(item as CFDictionary, nil)
    names?.set(serverName, forKey: "push.name.\(serverTag)")
  }

  static func remove(serverTag: String) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: serverTag,
      kSecAttrAccessGroup as String: group,
    ]
    SecItemDelete(query as CFDictionary)
    names?.removeObject(forKey: "push.name.\(serverTag)")
  }

  static func serverName(_ serverTag: String) -> String {
    names?.string(forKey: "push.name.\(serverTag)") ?? "Raindrop"
  }

  /// Every server's key.
  private static func all() -> [Data] {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccessGroup as String: group,
      kSecMatchLimit as String: kSecMatchLimitAll,
      kSecReturnData as String: true,
    ]
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return [] }
    return found as? [Data] ?? []
  }

  /// The payload of a push, opened with whichever server's key sealed it, as
  /// its JSON object; nil when none of them opens it.
  static func open(_ base64: String) -> [String: Any]? {
    guard let sealed = Data(base64Encoded: base64), sealed.count > 28 else { return nil }
    for key in all() {
      guard let box = try? AES.GCM.SealedBox(combined: sealed),
        let plaintext = try? AES.GCM.open(box, using: SymmetricKey(data: key)),
        let json = try? JSONSerialization.jsonObject(with: plaintext) as? [String: Any]
      else { continue }
      return json
    }
    return nil
  }
}
