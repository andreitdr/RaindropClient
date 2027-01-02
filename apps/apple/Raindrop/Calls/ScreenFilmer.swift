#if os(macOS)
import AppKit
import os
import ScreenCaptureKit

/// The Mac's screens and windows, and what is heard of them. That is all a Mac plays but for this app, or all that the
/// app plays whose window it is: the system takes sound apart by app, and never by window.
final class ScreenFilmer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let pictures = DispatchQueue(label: "com.raindrop.screen.pictures")
    /// Sound has a queue of its own, as it must not wait for a picture.
    private let sounds = DispatchQueue(label: "com.raindrop.screen.sounds", qos: .userInteractive)
    private let stream = OSAllocatedUnfairLock<SCStream?>(uncheckedState: nil)
    private let listener = OSAllocatedUnfairLock<CallFilm?>(uncheckedState: nil)
    /// Only touched where the pictures come.
    private var film: CallFilm?
    private var wanted: ScreenWish?
    /// How large what is shared is by itself, in pixels.
    private var size = CGSize.zero

    /// What small pictures fit into.
    private static let small = CGSize(width: 320, height: 180)
    /// How many of them are taken at once.
    private static let atOnce = 4

    func screens() async throws -> [SystemScreen]? {
        // The first time the system asks the person, and only they can change the answer afterwards.
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { return nil }
        let content = try await Self.content()
        let screens = content.displays.enumerated().map { at, display in
            let filter = SCContentFilter(display: display, excludingWindows: [])
            return (id: "screen \(display.displayID)", name: Self.name(display) ?? "Screen \(at + 1)", path: nil as String?, filter)
        }
        let windows = content.windows.filter(Self.isWorthSharing).map { window in
            let filter = SCContentFilter(desktopIndependentWindow: window)
            return (id: "window \(window.windowID)", name: Self.name(window), path: Self.path(window), filter)
        }
        let all = screens + windows
        var small: [Int: Data] = [:]
        await withTaskGroup(of: (Int, Data?).self) { group in
            for at in all.indices {
                if at >= Self.atOnce, let (done, picture) = await group.next() { small[done] = picture }
                // Nobody else touches it.
                nonisolated(unsafe) let filter = all[at].3
                group.addTask { (at, await Self.picture(filter)) }
            }
            for await (done, picture) in group { small[done] = picture }
        }
        return all.enumerated().map { at, source in
            SystemScreen(
                id: source.id, name: source.name, isWindow: at >= screens.count, path: source.path, picture: small[at]
            )
        }
    }

    private static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    }

    /// Not the app's own, nor the bits and pieces that programs have beside their windows.
    private static func isWorthSharing(_ window: SCWindow) -> Bool {
        let owner = window.owningApplication
        return window.windowLayer == 0 && window.frame.width >= 80 && window.frame.height >= 60
            && owner != nil && owner?.processID != ProcessInfo.processInfo.processIdentifier
            && !(window.title ?? "").isEmpty
    }

    private static func name(_ window: SCWindow) -> String {
        let title = window.title ?? "", owner = window.owningApplication?.applicationName ?? ""
        return owner.isEmpty || title.contains(owner) ? title : "\(title) — \(owner)"
    }

    /// Where the app is that it belongs to.
    private static func path(_ window: SCWindow) -> String? {
        window.owningApplication.flatMap { NSRunningApplication(processIdentifier: $0.processID)?.bundleURL?.path }
    }

    private static func name(_ display: SCDisplay) -> String? {
        let id = display.displayID
        return DispatchQueue.main.sync {
            let number = NSDeviceDescriptionKey("NSScreenNumber")
            return NSScreen.screens.first { $0.deviceDescription[number] as? CGDirectDisplayID == id }?.localizedName
        }
    }

    private static func picture(_ filter: SCContentFilter) async -> Data? {
        let settings = SCStreamConfiguration()
        let size = fit(filter.contentRect.size, into: small)
        (settings.width, settings.height) = (Int(size.width), Int(size.height))
        settings.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings) else {
            return nil
        }
        return image.jpeg
    }

    /// In the same shape, and never larger. The sides are even, as pictures of brightness and colour apart need them.
    private static func fit(_ size: CGSize, into room: CGSize) -> CGSize {
        let scale = min(1, room.width / max(1, size.width), room.height / max(1, size.height))
        func even(_ side: CGFloat) -> CGFloat { max(2, (side * scale / 2).rounded() * 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    func prepare(withSound _: Bool) async -> Bool { true }

    var noSound: WithoutSound? { nil }

    func start(_ wanted: ScreenWish, _ film: CallFilm) async throws -> ScreenBegun {
        await stop()
        let filter = try await Self.find(wanted.id)
        let scale = CGFloat(filter.pointPixelScale)
        let size = CGSize(width: filter.contentRect.width * scale, height: filter.contentRect.height * scale)
        let stream = SCStream(filter: filter, configuration: Self.settings(size, wanted), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: pictures)
        // Nothing comes of it until the settings ask for sound.
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sounds)
        pictures.sync {
            self.film = film
            self.wanted = wanted
            self.size = size
        }
        listener.withLockUnchecked { $0 = wanted.withSound ? film : nil }
        self.stream.withLockUnchecked { $0 = stream }
        try await stream.startCapture()
        return ScreenBegun(hasSound: wanted.withSound, noSound: nil)
    }

    /// The picture goes on.
    func setSound(_ isOn: Bool) async -> Bool {
        guard let stream = stream.withLockUnchecked({ $0 }) else { return false }
        let settings = pictures.sync { () -> SCStreamConfiguration? in
            wanted?.withSound = isOn
            listener.withLockUnchecked { $0 = isOn ? film : nil }
            return wanted.map { Self.settings(size, $0) }
        }
        guard let settings else { return false }
        do {
            try await stream.updateConfiguration(settings)
            return isOn
        } catch {
            Logger(subsystem: "com.raindrop", category: "calls").error("the sound of the share did not change: \(error)")
            listener.withLockUnchecked { $0 = nil }
            return false
        }
    }

    private static func find(_ id: String?) async throws -> SCContentFilter {
        let content = try await content()
        if let display = content.displays.first(where: { "screen \($0.displayID)" == id }) {
            return SCContentFilter(display: display, excludingWindows: [])
        }
        guard let window = content.windows.first(where: { "window \($0.windowID)" == id }) else {
            throw PlatformError.failed("it is not there any more")
        }
        return SCContentFilter(desktopIndependentWindow: window)
    }

    private static func settings(_ size: CGSize, _ wanted: ScreenWish) -> SCStreamConfiguration {
        let settings = SCStreamConfiguration()
        // Whichever way it is turned.
        let sides = [CGFloat(wanted.width), CGFloat(wanted.height)].sorted()
        let room = size.width >= size.height
            ? CGSize(width: sides[1], height: sides[0]) : CGSize(width: sides[0], height: sides[1])
        let fitted = fit(size, into: room)
        (settings.width, settings.height) = (Int(fitted.width), Int(fitted.height))
        settings.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        settings.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(wanted.frameRate))
        settings.showsCursor = true
        settings.scalesToFit = true
        // Everybody in the call would hear themselves otherwise.
        settings.excludesCurrentProcessAudio = true
        settings.capturesAudio = wanted.withSound
        settings.sampleRate = CallFilm.soundRate
        settings.channelCount = 2
        return settings
    }

    func stop() async {
        let stream = stream.withLockUnchecked { stream in
            defer { stream = nil }
            return stream
        }
        listener.withLockUnchecked { $0 = nil }
        pictures.sync { film = nil }
        try? await stream?.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of kind: SCStreamOutputType) {
        guard kind == .screen else {
            if kind == .audio { listener.withLockUnchecked { $0 }?.hear(sample) }
            return
        }
        let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard let about = all?.first, let status = about[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let picture = CMSampleBufferGetImageBuffer(sample)
        else { return }
        film?.take(picture)
        follow(about, stream)
    }

    /// A window that is made larger or smaller is sent in its new shape.
    private func follow(_ about: [SCStreamFrameInfo: Any], _ stream: SCStream) {
        guard let wanted, let place = about[.contentRect], let rect = CGRect(dictionaryRepresentation: place as! CFDictionary),
              let shown = about[.contentScale] as? CGFloat, let points = about[.scaleFactor] as? CGFloat, shown > 0
        else { return }
        let now = CGSize(width: rect.width / shown * points, height: rect.height / shown * points)
        guard abs(now.width - size.width) > 4 || abs(now.height - size.height) > 4 else { return }
        size = now
        stream.updateConfiguration(Self.settings(now, wanted)) { _ in }
    }

    func stream(_ stream: SCStream, didStopWithError _: any Error) {
        let isThisOne = self.stream.withLockUnchecked { $0 === stream }
        if isThisOne { pictures.async { self.film?.ended() } }
    }
}
#endif
