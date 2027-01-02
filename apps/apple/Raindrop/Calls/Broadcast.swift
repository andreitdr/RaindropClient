#if os(iOS)
import CoreImage
import os
import ReplayKit
import UIKit

/// The whole screen of an iPhone or iPad before iOS 27.2. That gives an app only its own, and everything else to the extension in
/// `RaindropBroadcast`, which the person starts on a sheet of the system's and which hands its pictures over to here.
final class BroadcastFilmer: PhoneFilmer, @unchecked Sendable {
    private struct State {
        var reader: BroadcastReader?
        /// Hears when the person ends it outside of the app.
        var ending: BroadcastLink.Hearing?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// The system does not say when its sheet is put away, so this is how long it may take to be answered.
    private static let toBeAnswered = Duration.seconds(45)

    /// Shows the system's sheet, and waits until the broadcast runs.
    func prepare(withSound _: Bool) async -> Bool {
        let (started, starting) = AsyncStream.makeStream(of: Void.self)
        let hearing = BroadcastLink.Hearing(BroadcastLink.started) { starting.yield() }
        guard await Self.ask() else { return false }
        let hasBegun = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in started { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: Self.toBeAnswered)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        withExtendedLifetime(hearing) {}
        return hasBegun
    }

    @MainActor private static func ask() -> Bool {
        let picker = RPSystemBroadcastPickerView()
        picker.preferredExtension = Bundle.main.bundleIdentifier.map { $0 + ".RaindropBroadcast" }
        picker.showsMicrophoneButton = false
        guard let button = picker.subviews.compactMap({ $0 as? UIButton }).first else { return false }
        button.sendActions(for: .touchUpInside)
        return true
    }

    /// What the extension is given of the sound may have the call in it, and nobody has seen that it has not.
    var noSound: WithoutSound? { .needsNewerSystem }

    func setSound(_: Bool) async -> Bool { false }

    func start(_: ScreenWish, _ film: CallFilm) async throws -> ScreenBegun {
        let reader = try BroadcastReader(film)
        let ending = BroadcastLink.Hearing(BroadcastLink.stopped) { film.ended() }
        state.withLockUnchecked { $0 = State(reader: reader, ending: ending) }
        return ScreenBegun(hasSound: false, noSound: noSound)
    }

    func stop() async {
        let was = state.withLockUnchecked { state in
            defer { state = State() }
            return state
        }
        was.reader?.close()
        BroadcastLink.post(BroadcastLink.stopRequested)
    }
}

/// Takes what the extension sends, one picture after the other.
private final class BroadcastReader: @unchecked Sendable {
    private let listener: Int32
    private let film: CallFilm
    private let context = CIContext()
    private let isClosed = OSAllocatedUnfairLock(initialState: false)
    private var pool: CVPixelBufferPool?

    init(_ film: CallFilm) throws {
        guard var address = BroadcastLink.address else { throw PlatformError.failed("the app has no place for its pictures") }
        withUnsafeBytes(of: &address.sun_path) { _ = unlink($0.bindMemory(to: CChar.self).baseAddress!) }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0, address.with({ bind(listener, $0, $1) }) == 0, listen(listener, 1) == 0 else {
            throw PlatformError.failed(String(cString: strerror(errno)))
        }
        self.listener = listener
        self.film = film
        Thread.detachNewThread { self.read() }
    }

    func close() {
        isClosed.withLock { isClosed in
            guard !isClosed else { return }
            isClosed = true
            // Whatever waits on it goes on at once.
            shutdown(listener, SHUT_RDWR)
            Darwin.close(listener)
        }
    }

    private func read() {
        let sender = accept(listener, nil, nil)
        guard sender >= 0 else { return }
        defer { Darwin.close(sender) }
        while !isClosed.withLock({ $0 }), let head = take(BroadcastLink.Head.length, from: sender).flatMap(BroadcastLink.Head.init),
              let jpeg = take(Int(head.count), from: sender)
        {
            autoreleasepool { show(jpeg, orientation: head.orientation) }
        }
        if !isClosed.withLock({ $0 }) { film.ended() }
    }

    private func take(_ count: Int, from sender: Int32) -> Data? {
        var bytes = Data(count: count), filled = 0
        while filled < count {
            let got = bytes.withUnsafeMutableBytes { Darwin.read(sender, $0.baseAddress! + filled, count - filled) }
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { return nil }
            filled += got
        }
        return bytes
    }

    private func show(_ jpeg: Data, orientation: UInt32) {
        guard let picture = CIImage(data: jpeg) else { return }
        let upright = picture.oriented(CGImagePropertyOrientation(rawValue: orientation) ?? .up)
        let (width, height) = (Int(upright.extent.width) & ~1, Int(upright.extent.height) & ~1)
        guard let buffer = pool.buffer(width, height) else { return }
        context.render(upright, to: buffer)
        film.take(buffer)
    }
}
#endif
