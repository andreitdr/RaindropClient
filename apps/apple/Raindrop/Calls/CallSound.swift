#if os(iOS)
import AVFoundation
import os

/// Where a call comes out of a phone. WebRTC opens the microphone and the speaker by itself, and in doing so forgets what
/// was chosen, which is why it is said again each time the system finds another way for the sound.
final class CallSound: @unchecked Sendable {
    private let isLoud = OSAllocatedUnfairLock<Bool?>(initialState: nil)
    /// Whether other apps are to play beside the call, as they are shared with their sound.
    private let isShared = OSAllocatedUnfairLock(initialState: false)
    private let queue = DispatchQueue(label: "com.raindrop.sound")
    private let observer: any NSObjectProtocol

    init() {
        let (isLoud, queue) = (isLoud, queue)
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { _ in
            queue.async { if let isLoud = isLoud.withLock({ $0 }) { Self.route(isLoud) } }
        }
    }

    deinit { NotificationCenter.default.removeObserver(observer) }

    func begin(isLoud: Bool) {
        self.isLoud.withLock { $0 = isLoud }
        queue.sync {
            do {
                try takeRoom()
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                Logger(subsystem: "com.raindrop", category: "calls").error("no room for the call's sound: \(error)")
            }
            Self.route(isLoud)
        }
    }

    /// An app that plays would end the call's sound otherwise, and the call's would end that app's.
    func setShared(_ isShared: Bool) {
        let was = self.isShared.withLock { was in
            defer { was = isShared }
            return was
        }
        guard was != isShared, let isLoud = isLoud.withLock({ $0 }) else { return }
        queue.async {
            do {
                try self.takeRoom()
            } catch {
                Logger(subsystem: "com.raindrop", category: "calls").error("other apps do not play beside the call: \(error)")
            }
            Self.route(isLoud)
        }
    }

    private func takeRoom() throws {
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP, .allowBluetoothA2DP]
        if isShared.withLock({ $0 }) { options.insert(.mixWithOthers) }
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: options)
    }

    func setLoud(_ isLoud: Bool) {
        self.isLoud.withLock { $0 = isLoud }
        queue.async { Self.route(isLoud) }
    }

    func end() {
        isLoud.withLock { $0 = nil }
        // Whatever played before the call goes on.
        queue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    /// Only between the phone's own two: whatever is plugged in or connected goes before both.
    private static func route(_ isLoud: Bool) {
        let session = AVAudioSession.sharedInstance()
        let now = session.currentRoute.outputs.map(\.portType)
        if isLoud, now.contains(.builtInReceiver) {
            try? session.overrideOutputAudioPort(.speaker)
        } else if !isLoud, now.contains(.builtInSpeaker), !session.currentRoute.inputs.isEmpty {
            try? session.overrideOutputAudioPort(.none)
        }
    }
}
#endif
