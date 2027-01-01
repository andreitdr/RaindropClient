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
import PhotosUI
import UIKit
#endif

/// What the core asks of the system. Not on the main thread, but for `copy`, which goes there itself.
final class ApplePlatform: Platform {
    private let logger = Logger(subsystem: "com.raindrop", category: "core")

    @MainActor static var host: Host {
        #if os(macOS)
        // Never the network's idea of it, which can take seconds to ask for.
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String?
        let hasLiveActivities = if #available(macOS 27.3, *) { true } else { false }
        return Host(
            system: .macos, name: name, folder: folder.path, cache: cache.path, showsCalls: hasLiveActivities
        )
        #else
        return Host(
            system: .ios, name: UIDevice.current.name, folder: folder.path, cache: cache.path, showsCalls: true
        )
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
        guard let data = try read(item(key)) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else {
            throw PlatformError.Failed(reason: "What the keychain returned for \(key) cannot be read.")
        }
        return text
    }

    func writeSecret(key: String, value: String) throws {
        // Messages arrive while the phone is locked, and nothing is of use on another device.
        try write(item(key), Data(value.utf8), kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    func deleteSecret(key: String) throws { try delete(item(key)) }

    /// What iCloud Keychain carries to the person's other phones, and to a new one, encrypted end to end. The keychain
    /// keeps such items apart from those that stay on the device.
    private var identityBackup: [CFString: Any] {
        item("raindrop.identity_backup").merging([kSecAttrSynchronizable: true]) { $1 }
    }

    func isCloudEncrypted() async throws -> Bool { true }

    func readCloud() async throws -> Data? { try read(identityBackup) }

    func writeCloud(bytes: Data) async throws {
        try write(identityBackup, bytes, kSecAttrAccessibleWhenUnlocked)
    }

    func deleteCloud() async throws { try delete(identityBackup) }

    private func read(_ item: [CFString: Any]) throws -> Data? {
        let query = item.merging([kSecReturnData: true]) { $1 }
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return found as? Data
    }

    private func write(_ item: [CFString: Any], _ data: Data, _ accessible: CFString) throws {
        let new = [kSecValueData: data]
        let status = SecItemUpdate(item as CFDictionary, new as CFDictionary)
        guard status == errSecItemNotFound else { return try check(status) }
        let added = item.merging([kSecValueData: data, kSecAttrAccessible: accessible]) { $1 }
        try check(SecItemAdd(added as CFDictionary, nil))
    }

    private func delete(_ item: [CFString: Any]) throws {
        let status = SecItemDelete(item as CFDictionary)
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

    // MARK: The network

    private let discovery = OSAllocatedUnfairLock<Discovery?>(initialState: nil)

    func startDiscovery(kind: String, own: NetworkService, heard: HeardServices) async throws {
        let started = Discovery(kind: kind, heard: heard)
        try started.start(own)
        replace(with: started)
    }

    func stopDiscovery() async { replace(with: nil) }

    private func replace(with new: Discovery?) {
        let before = discovery.withLock { now in
            defer { now = new }
            return now
        }
        before?.stop()
    }

    // MARK: Notifications

    func allowNotifications() async -> Bool { await Notifications.shared.allow() }

    func showNotification(notification: MessageNotification) { Notifications.shared.show(notification) }

    func clearNotifications(server: String, channel: String?) {
        Notifications.shared.clear(server: server, channel: channel)
    }

    #if os(macOS)
    /// Nothing pushes to a Mac: the app goes on without its window, and hears everything itself.
    func pushToken() async -> PushToken? { nil }

    func keepPushKey(server _: String, key _: PushKey?) {}
    #else
    func pushToken() async -> PushToken? {
        await PushDelegate.token().map { PushToken(service: .apple, token: $0, app: Bundle.main.bundleIdentifier ?? "") }
    }

    func keepPushKey(server: String, key: PushKey?) {
        guard let key else { return PushKeys.forget(server) }
        let status = PushKeys.keep(key.key, of: server, name: key.serverName)
        if status != errSecSuccess { logger.error("a push key could not be kept (\(status))") }
    }
    #endif

    // MARK: Files

    func pickPicture(folder: String) async -> String? {
        #if os(macOS)
        let chosen = await MainActor.run {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            return panel.runModal() == .OK ? panel.url.flatMap { try? Data(contentsOf: $0) } : nil
        }
        #else
        let chosen = await PicturePicker.open()
        #endif
        guard let chosen else { return nil }
        // As a JPEG, which what cameras make is not always.
        let picture = CGImageSourceCreateWithData(chosen as CFData, nil).flatMap { CGImage.from($0, longestEdge: 1024) }
        let copy = URL(filePath: folder).appending(path: "picture")
        return (try? (picture?.jpeg ?? chosen).write(to: copy)).map { copy.path }
    }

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

extension CGImage {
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
        guard open == nil, let top = UIApplication.shared.top else { return [] }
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

/// The person's photos. The app sees only the one they choose, and needs no leave for it.
@MainActor
private final class PicturePicker: NSObject, PHPickerViewControllerDelegate {
    private static var open: PicturePicker?
    private let done: CheckedContinuation<Data?, Never>

    private init(_ done: CheckedContinuation<Data?, Never>) { self.done = done }

    static func open() async -> Data? {
        guard open == nil, let top = UIApplication.shared.top else { return nil }
        var wanted = PHPickerConfiguration()
        wanted.filter = .images
        let picker = PHPickerViewController(configuration: wanted)
        return await withCheckedContinuation {
            let delegate = PicturePicker($0)
            open = delegate
            picker.delegate = delegate
            top.present(picker, animated: true)
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        Self.open = nil
        picker.dismiss(animated: true)
        guard let chosen = results.first?.itemProvider else { return done.resume(returning: nil) }
        let done = done
        _ = chosen.loadDataRepresentation(for: .image) { data, _ in done.resume(returning: data) }
    }
}

private extension UIApplication {
    /// What is over everything else, which something of the system's can be shown over.
    var top: UIViewController? {
        var top = connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let over = top?.presentedViewController { top = over }
        return top
    }
}
#endif
