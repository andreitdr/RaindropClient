import CoreImage
import os
import ReplayKit

/// The screen of this iPhone or iPad, on its way to Raindrop while it is shared in a call.
///
/// The system starts this small process when the person taps Start Broadcast, and stops it when they do. It has no part
/// in the call: it hands each picture to the app, which encrypts and sends it. The system ends it without notice above
/// about 50 MB of memory, so a picture is only worked on when the last one is done, and none ever waits.
final class SampleHandler: RPBroadcastSampleHandler, @unchecked Sendable {
    /// The most a share is sent at from here.
    private static let framesPerSecond = 30.0
    private static let longSide: CGFloat = 1920
    private static let shortSide: CGFloat = 1080

    /// What is on a screen is mostly writing, and is made smaller once more on its way.
    private static let quality = 0.85

    /// How long the app has to open its end, which it does once the server has agreed. A broadcast without a call behind
    /// it is never answered, and ends by itself.
    private static let toBeAnswered: TimeInterval = 20

    /// Everything about the socket happens here, one thing at a time.
    private let queue = DispatchQueue(label: "com.raindrop.broadcast")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var socket: Int32 = -1
    private var isOver = false
    private var asking: BroadcastLink.Hearing?

    private struct Pace {
        var isBusy = false
        var last = CMTime.invalid
    }

    private let pace = OSAllocatedUnfairLock(initialState: Pace())

    override func broadcastStarted(withSetupInfo _: [String: NSObject]?) {
        // The app waits for this before it tells the server anything.
        BroadcastLink.post(BroadcastLink.started)
        asking = BroadcastLink.Hearing(BroadcastLink.stopRequested) { [weak self] in
            guard let self else { return }
            queue.async { self.finish("Screen sharing has ended.") }
        }
        let until = Date(timeIntervalSinceNow: Self.toBeAnswered)
        queue.async { self.connect(until: until) }
    }

    override func broadcastFinished() {
        // Wherever it was ended, this is what ends the share.
        BroadcastLink.post(BroadcastLink.stopped)
        asking = nil
        queue.sync {
            isOver = true
            disconnect()
        }
    }

    override func processSampleBuffer(_ sample: CMSampleBuffer, with kind: RPSampleBufferType) {
        // A whole screen is shared without sound, on every system.
        guard kind == .video, takes(CMSampleBufferGetPresentationTimeStamp(sample)) else { return }
        nonisolated(unsafe) let sample = sample
        queue.async {
            autoreleasepool { self.send(sample) }
            self.pace.withLock { $0.isBusy = false }
        }
    }

    private func takes(_ time: CMTime) -> Bool {
        pace.withLock { pace in
            if pace.isBusy { return false }
            if pace.last.isValid, time.isValid {
                let since = CMTimeGetSeconds(time - pace.last)
                // A little sooner than that, so that sixty a second give every other one and not every third.
                if since >= 0, since < 0.9 / Self.framesPerSecond { return false }
            }
            pace.last = time
            pace.isBusy = true
            return true
        }
    }

    private func send(_ sample: CMSampleBuffer) {
        guard socket >= 0, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        // The picture comes the way the device is built, whichever way it is held.
        let key = RPVideoSampleOrientationKey as CFString
        let turned = CMGetAttachment(sample, key: key, attachmentModeOut: nil) as? NSNumber
        var image = CIImage(cvPixelBuffer: pixels)
        let size = image.extent.size
        let scale = min(
            1, Self.longSide / max(size.width, size.height), Self.shortSide / min(size.width, size.height)
        )
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let colors = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colors, options: [quality: Self.quality])
        else { return }
        let orientation = turned?.uint32Value ?? CGImagePropertyOrientation.up.rawValue
        let head = BroadcastLink.Head(count: jpeg.count, orientation: orientation)
        // The app has closed its end: the share is over, and with it the reason for this.
        if !write(head.bytes) || !write(jpeg) { finish("Screen sharing has ended.") }
    }

    private func write(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let wrote = Darwin.write(socket, bytes.baseAddress! + written, bytes.count - written)
                if wrote < 0, errno == EINTR { continue }
                guard wrote > 0 else { return false }
                written += wrote
            }
            return true
        }
    }

    /// Tries the app's socket until it is there.
    private func connect(until: Date) {
        if isOver || open() { return }
        guard Date() < until else { return finish("Start sharing from a call in Raindrop.") }
        queue.asyncAfter(deadline: .now() + 0.1) { self.connect(until: until) }
    }

    private func open() -> Bool {
        guard var address = BroadcastLink.address else { return false }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        // Writing to an end that is closed fails, instead of ending this process.
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard address.with({ Darwin.connect(descriptor, $0, $1) }) == 0 else {
            close(descriptor)
            return false
        }
        socket = descriptor
        return true
    }

    private func disconnect() {
        if socket >= 0 { close(socket) }
        socket = -1
    }

    /// iOS shows the person the reason, in an alert of its own.
    private func finish(_ reason: String) {
        guard !isOver else { return }
        isOver = true
        disconnect()
        // The system does not say that one is finished which ended itself.
        BroadcastLink.post(BroadcastLink.stopped)
        finishBroadcastWithError(
            NSError(domain: "com.raindrop.broadcast", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
        )
    }
}
