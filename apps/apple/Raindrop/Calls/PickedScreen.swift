#if os(iOS)
import CoreImage
import os
import ScreenCaptureKit

/// What an iPhone or iPad shares its screen with. iOS has two ways for it.
protocol PhoneFilmer: Sendable {
    /// Has the system ask the person. Returns whether they agree.
    func prepare(withSound: Bool) async -> Bool
    func start(_ wanted: ScreenWish, _ film: CallFilm) async throws -> ScreenBegun
    func setSound(_ isOn: Bool) async -> Bool
    func stop() async
    /// Why the sound of the screen cannot be shared.
    var noSound: WithoutSound? { get }
}

/// The whole screen. From iOS 27.2 on the app takes it by itself, with what the other apps play, and its own sound is left
/// out. In 27.0 that was left out by name only, and everybody in the call would hear themselves. So up to then the
/// extension does it, without sound.
final class ScreenFilmer: Sendable {
    private let filmer: any PhoneFilmer = if #available(iOS 27.2, *) { PickedScreen() } else { BroadcastFilmer() }

    var noSound: WithoutSound? { filmer.noSound }

    func screens() async throws -> [SystemScreen]? { [] }
    func prepare(withSound: Bool) async -> Bool { await filmer.prepare(withSound: withSound) }

    func start(_ wanted: ScreenWish, _ film: CallFilm) async throws -> ScreenBegun {
        try await filmer.start(wanted, film)
    }

    func setSound(_ isOn: Bool) async -> Bool { await filmer.setSound(isOn) }
    func stop() async { await filmer.stop() }
}

@available(iOS 27.2, *)
private final class PickedScreen: NSObject, PhoneFilmer, SCStreamOutput, SCStreamDelegate, SCContentSharingPickerObserver,
    @unchecked Sendable
{
    private struct State {
        /// Whoever waits for the person's answer.
        var asking: CheckedContinuation<SCContentFilter?, Never>?
        var filter: SCContentFilter?
        var stream: SCStream?
        var wanted: ScreenWish?
        /// Whoever listens, while the sound is shared.
        var listener: CallFilm?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let pictures = DispatchQueue(label: "com.raindrop.screen.pictures")
    /// Sound has a queue of its own, as it must not wait for a picture.
    private let sounds = DispatchQueue(label: "com.raindrop.screen.sounds", qos: .userInteractive)
    private let context = CIContext()
    /// These two are only touched where the pictures come.
    private var film: CallFilm?
    private var pool: CVPixelBufferPool?

    var noSound: WithoutSound? { nil }

    func prepare(withSound _: Bool) async -> Bool {
        let picker = SCContentSharingPicker.shared
        guard picker.isAvailable else { return false }
        picker.add(self)
        picker.isActive = true
        let filter = await withCheckedContinuation { asking in
            answer(nil)
            state.withLockUnchecked { $0.asking = asking }
            Task { @MainActor in picker.present() }
        }
        state.withLockUnchecked { $0.filter = filter }
        if filter == nil { rest() }
        return filter != nil
    }

    private func answer(_ filter: SCContentFilter?) {
        let asking = state.withLockUnchecked { state in
            defer { state.asking = nil }
            return state.asking
        }
        nonisolated(unsafe) let filter = filter
        asking?.resume(returning: filter)
    }

    /// Nobody is offered to share anything with Raindrop while there is no call for it.
    private func rest() {
        let picker = SCContentSharingPicker.shared
        picker.isActive = false
        picker.remove(self)
    }

    func contentSharingPicker(_: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for _: SCStream?) {
        answer(filter)
    }

    func contentSharingPicker(_: SCContentSharingPicker, didCancelFor _: SCStream?) { answer(nil) }

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Logger(subsystem: "com.raindrop", category: "calls").error("the system does not ask for the screen: \(error)")
        answer(nil)
    }

    func start(_ wanted: ScreenWish, _ film: CallFilm) async throws -> ScreenBegun {
        guard let filter = state.withLockUnchecked({ $0.filter }) else { throw PlatformError.failed("the person was not asked") }
        let stream = SCStream(filter: filter, configuration: Self.settings(filter, wanted), delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: pictures)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sounds)
        pictures.sync { self.film = film }
        state.withLockUnchecked { state in
            state.stream = stream
            state.wanted = wanted
            state.listener = wanted.withSound ? film : nil
        }
        try await stream.startCapture()
        return ScreenBegun(hasSound: wanted.withSound, noSound: nil)
    }

    /// The picture goes on.
    func setSound(_ isOn: Bool) async -> Bool {
        let film = pictures.sync { self.film }
        let changed = state.withLockUnchecked { state -> (SCStream, SCStreamConfiguration)? in
            guard let stream = state.stream, let filter = state.filter, state.wanted != nil else { return nil }
            state.wanted?.withSound = isOn
            state.listener = isOn ? film : nil
            return (stream, Self.settings(filter, state.wanted!))
        }
        guard let (stream, settings) = changed else { return false }
        do {
            try await stream.updateConfiguration(settings)
            return isOn
        } catch {
            Logger(subsystem: "com.raindrop", category: "calls").error("the sound of the share did not change: \(error)")
            state.withLockUnchecked { $0.listener = nil }
            return false
        }
    }

    private static func settings(_ filter: SCContentFilter, _ wanted: ScreenWish) -> SCStreamConfiguration {
        let settings = SCStreamConfiguration()
        let points = CGFloat(filter.pointPixelScale)
        let size = CGSize(width: filter.contentRect.width * points, height: filter.contentRect.height * points)
        // Whichever way it is held, and even, as pictures of brightness and colour apart need it.
        let room = [CGFloat(wanted.width), CGFloat(wanted.height)].sorted(), sides = [size.width, size.height].sorted()
        let scale = min(1, room[0] / max(1, sides[0]), room[1] / max(1, sides[1]))
        func even(_ side: CGFloat) -> Int { max(2, Int((side * scale / 2).rounded()) * 2) }
        (settings.width, settings.height) = (even(size.width), even(size.height))
        settings.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(wanted.frameRate))
        // Everybody in the call would hear themselves otherwise.
        settings.excludesCurrentProcessAudio = true
        settings.capturesAudio = wanted.withSound
        settings.sampleRate = CallFilm.soundRate
        settings.channelCount = 2
        return settings
    }

    func stop() async {
        answer(nil)
        let stream = state.withLockUnchecked { state in
            defer { state = State() }
            return state.stream
        }
        pictures.sync { film = nil }
        try? await stream?.stopCapture()
        rest()
    }

    func stream(_: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of kind: SCStreamOutputType) {
        switch kind {
        case .audio: state.withLockUnchecked { $0.listener }?.hear(sample)
        case .screen: show(sample)
        default: break
        }
    }

    private func show(_ sample: CMSampleBuffer) {
        let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard let film, let about = all?.first, let status = about[.status] as? Int,
              status == SCFrameStatus.complete.rawValue, let picture = CMSampleBufferGetImageBuffer(sample)
        else { return }
        let turned = (about[.videoOrientation] as? NSNumber).flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) }
        guard let turned, turned != .up else { return film.take(picture) }
        // It comes the way the device is built, whichever way it is held.
        autoreleasepool {
            let upright = CIImage(cvPixelBuffer: picture).oriented(turned)
            let (width, height) = (Int(upright.extent.width) & ~1, Int(upright.extent.height) & ~1)
            guard let buffer = pool.buffer(width, height) else { return }
            context.render(upright, to: buffer)
            film.take(buffer)
        }
    }

    func stream(_ stream: SCStream, didStopWithError _: any Error) {
        let isThisOne = state.withLockUnchecked { $0.stream === stream }
        if isThisOne { pictures.async { self.film?.ended() } }
    }
}

extension CVPixelBufferPool? {
    /// Room for a picture of this size, which is another once the phone was turned.
    mutating func buffer(_ width: Int, _ height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let self { CVPixelBufferPoolCreatePixelBuffer(nil, self, &buffer) }
        if let buffer, CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height { return buffer }
        let look: [CFString: Any] = [
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, look as CFDictionary, &pool)
        self = pool
        guard let pool else { return nil }
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
#endif
