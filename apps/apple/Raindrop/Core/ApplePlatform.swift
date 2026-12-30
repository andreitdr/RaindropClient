import AVFoundation
import Foundation
import ImageIO
import LocalAuthentication
import os
import Security
import UniformTypeIdentifiers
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

    // MARK: Files

    #if os(macOS)
    func pickFiles(folder _: String) async -> [PickedFile] {
        await MainActor.run {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = true
            guard panel.runModal() == .OK else { return [] }
            return panel.urls.map { PickedFile(name: $0.lastPathComponent, path: $0.path) }
        }
    }

    func choosePlace(name: String) async -> SavePlace {
        await MainActor.run {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            guard panel.runModal() == .OK, let url = panel.url else { return .nowhere }
            return .path(path: url.path)
        }
    }

    func exportFile(path _: String, name _: String, mimeType _: String) async throws -> Bool { false }
    #else
    func pickFiles(folder _: String) async -> [PickedFile] {
        // The system hands over copies, which it erases again by itself.
        let files = await DocumentPicker.open { UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true) }
        return files.map { PickedFile(name: $0.lastPathComponent, path: $0.path) }
    }

    func choosePlace(name _: String) async -> SavePlace { .later }

    func exportFile(path: String, name _: String, mimeType _: String) async throws -> Bool {
        let file = URL(filePath: path)
        return await !DocumentPicker.open { UIDocumentPickerViewController(forExporting: [file], asCopy: true) }.isEmpty
    }
    #endif

    func videoStill(path: String) async -> VideoStill? {
        let video = AVURLAsset(url: URL(filePath: path))
        guard let track = try? await video.loadTracks(withMediaType: .video).first,
              let (size, turn) = try? await track.load(.naturalSize, .preferredTransform),
              let length = try? await video.load(.duration)
        else { return nil }
        let images = AVAssetImageGenerator(asset: video)
        images.appliesPreferredTrackTransform = true
        images.maximumSize = CGSize(width: 640, height: 640)
        // The very first is often black.
        let time = CMTimeMinimum(CMTime(seconds: 1, preferredTimescale: 600), CMTimeMultiplyByFloat64(length, multiplier: 0.1))
        guard let still = try? await images.image(at: time).image, let jpeg = still.jpeg else { return nil }
        let seen = size.applying(turn)
        return VideoStill(
            image: jpeg, width: UInt32(abs(seen.width)), height: UInt32(abs(seen.height)),
            durationMs: length.isNumeric ? Int64(length.seconds * 1000) : nil
        )
    }

    // MARK: The log

    func log(level: LogLevel, line: String) {
        switch level {
        case .error: logger.error("\(line, privacy: .public)")
        case .warning: logger.warning("\(line, privacy: .public)")
        case .info: logger.info("\(line, privacy: .public)")
        }
    }
}

private extension CGImage {
    var jpeg: Data? {
        let data = NSMutableData()
        let kind = UTType.jpeg.identifier as CFString
        guard let file = CGImageDestinationCreateWithData(data, kind, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, self, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

#if os(iOS)
/// The system's own view of the files on the phone, over whatever is shown.
@MainActor
private final class DocumentPicker: NSObject, UIDocumentPickerDelegate {
    /// Held until the person is done, as the picker does not.
    private static var open: DocumentPicker?
    private let done: CheckedContinuation<[URL], Never>

    private init(_ done: CheckedContinuation<[URL], Never>) { self.done = done }

    static func open(_ make: @MainActor () -> UIDocumentPickerViewController) async -> [URL] {
        guard open == nil, let window = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, var top = window.rootViewController
        else { return [] }
        while let over = top.presentedViewController { top = over }
        let picker = make()
        picker.allowsMultipleSelection = true
        return await withCheckedContinuation {
            let delegate = DocumentPicker($0)
            open = delegate
            picker.delegate = delegate
            top.present(picker, animated: true)
        }
    }

    private func finish(_ files: [URL]) {
        Self.open = nil
        done.resume(returning: files)
    }

    func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt files: [URL]) { finish(files) }
    func documentPickerWasCancelled(_: UIDocumentPickerViewController) { finish([]) }
}
#endif
