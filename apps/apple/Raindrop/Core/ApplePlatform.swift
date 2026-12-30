import Foundation
import LocalAuthentication
import os
import Security
#if os(macOS)
import AppKit
import SystemConfiguration
#else
import UIKit
#endif

/// What the core asks of the system. Not on the main thread, but for `copy`, which goes there itself.
final class ApplePlatform: Platform {
    private let logger = Logger(subsystem: "com.raindrop", category: "core")

    @MainActor static var host: Host {
        #if os(macOS)
        // Never the network's idea of it, which can take seconds to ask for.
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String?
        return Host(system: .macos, name: name, folder: folder.path, cache: cache.path)
        #else
        return Host(system: .ios, name: UIDevice.current.name, folder: folder.path, cache: cache.path)
        #endif
    }

    /// Kept out of backups: what is in it opens only with keys that never leave this device.
    private static var folder: URL {
        var folder = URL.applicationSupportDirectory.appending(path: "Raindrop", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        return folder
    }

    /// The core makes it.
    private static var cache: URL { .cachesDirectory.appending(path: "Raindrop", directoryHint: .isDirectory) }

    // MARK: The keychain

    private func item(_ key: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.raindrop.secrets",
            kSecAttrAccount: key,
        ]
    }

    func readSecret(key: String) throws -> String? {
        var query = item(key)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = found as? Data, let text = String(data: data, encoding: .utf8) else {
            throw PlatformError.Failed(reason: "What the keychain returned for \(key) cannot be read.")
        }
        return text
    }

    func writeSecret(key: String, value: String) throws {
        let new = [kSecValueData: Data(value.utf8)]
        let status = SecItemUpdate(item(key) as CFDictionary, new as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        var added = item(key).merging(new) { $1 }
        // Messages arrive while the phone is locked, and nothing is of use on another device.
        added[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        try check(SecItemAdd(added as CFDictionary, nil))
    }

    func deleteSecret(key: String) throws {
        let status = SecItemDelete(item(key) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func check(_ status: OSStatus) throws {
        guard status != errSecSuccess else { return }
        let words = SecCopyErrorMessageString(status, nil) as String? ?? "The keychain failed."
        throw PlatformError.Failed(reason: "\(words) (\(status))")
    }

    // MARK: The owner

    func canCheckOwner() -> Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    func isOwner(reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }

    // MARK: The rest

    /// iOS asks by itself, the first time a machine on the person's own network is reached for.
    func allowReaching(host: String) async -> Bool { false }

    func copy(text: String) {
        DispatchQueue.main.async {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            #else
            UIPasteboard.general.string = text
            #endif
        }
    }

    func log(level: LogLevel, line: String) {
        switch level {
        case .error: logger.error("\(line, privacy: .public)")
        case .warning: logger.warning("\(line, privacy: .public)")
        case .info: logger.info("\(line, privacy: .public)")
        }
    }
}
