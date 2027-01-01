import AVFoundation

/// The camera, for as long as somebody wants its pictures.
final class CameraFilmer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    /// Everything but the pictures happens here, one thing at a time.
    private let queue = DispatchQueue(label: "com.raindrop.camera")
    private let pictures = DispatchQueue(label: "com.raindrop.camera.pictures")
    private var session: AVCaptureSession?
    private var observers: [any NSObjectProtocol] = []
    /// Only touched where the pictures come.
    private var film: CallFilm?
    #if os(iOS)
    private var turning: (AVCaptureDevice.RotationCoordinator, NSKeyValueObservation)?
    #endif

    private static var devices: [AVCaptureDevice] {
        #if os(iOS)
        let kinds: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .builtInUltraWideCamera, .external]
        #else
        let kinds: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera]
        #endif
        return AVCaptureDevice.DiscoverySession(deviceTypes: kinds, mediaType: .video, position: .unspecified).devices
    }

    static var cameras: [SystemCamera] {
        devices.map { SystemCamera(id: $0.uniqueID, name: $0.localizedName, isFront: looksAtThePerson($0)) }
    }

    /// A computer's looks at whoever uses it, and says nothing of where it is.
    private static func looksAtThePerson(_ device: AVCaptureDevice) -> Bool { device.position != .back }

    private static func find(_ id: String?) throws -> AVCaptureDevice {
        guard let id else {
            #if os(iOS)
            let usual = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            #else
            let usual = AVCaptureDevice.systemPreferredCamera
            #endif
            guard let camera = usual ?? devices.first else { throw PlatformError.failed("no camera was found") }
            return camera
        }
        guard let camera = devices.first(where: { $0.uniqueID == id }) else {
            throw PlatformError.failed("that camera is not connected")
        }
        return camera
    }

    func start(_ wanted: CameraWish, _ film: CallFilm) async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw PlatformError.failed("Raindrop is not allowed to use it")
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { done.resume(with: Result { try self.open(wanted, film) }) }
        }
    }

    func stop() async {
        await withCheckedContinuation { done in
            queue.async {
                self.close()
                done.resume()
            }
        }
    }

    private func open(_ wanted: CameraWish, _ film: CallFilm) throws {
        close()
        let camera = try Self.find(wanted.camera), session = AVCaptureSession(), output = AVCaptureVideoDataOutput()
        let input = try AVCaptureDeviceInput(device: camera)
        session.beginConfiguration()
        #if os(iOS)
        // The call's sound is seen to elsewhere.
        session.automaticallyConfiguresApplicationAudioSession = false
        #endif
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw PlatformError.failed("another program may be using it")
        }
        session.addInput(input)
        session.addOutput(output)
        // No smaller than what is wanted, as the rest is made to fit later.
        let presets: [AVCaptureSession.Preset] = wanted.height > 540 ? [.hd1280x720] : [.iFrame960x540, .hd1280x720]
        if let preset = presets.first(where: session.canSetSessionPreset) { session.sessionPreset = preset }
        session.commitConfiguration()
        pace(camera, wanted.frameRate)
        #if os(iOS)
        if let connection = output.connection(with: .video) { turn(connection, with: camera) }
        #endif
        pictures.sync { self.film = film }
        output.setSampleBufferDelegate(self, queue: pictures)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { _ in
                film.ended()
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: camera, queue: nil) { _ in
                film.ended()
            },
        ]
        self.session = session
        session.startRunning()
        guard session.isRunning else {
            close()
            throw PlatformError.failed("another program may be using it")
        }
    }

    private func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        #if os(iOS)
        turning = nil
        #endif
        session?.stopRunning()
        session = nil
        pictures.sync { film = nil }
    }

    /// As many pictures a second as are wanted, if the camera has that.
    private func pace(_ camera: AVCaptureDevice, _ frameRate: UInt32) {
        let ranges = camera.activeFormat.videoSupportedFrameRateRanges
        guard ranges.contains(where: { $0.minFrameRate <= Double(frameRate) && Double(frameRate) <= $0.maxFrameRate }),
              (try? camera.lockForConfiguration()) != nil
        else { return }
        let duration = CMTime(value: 1, timescale: CMTimeScale(frameRate))
        camera.activeVideoMinFrameDuration = duration
        camera.activeVideoMaxFrameDuration = duration
        camera.unlockForConfiguration()
    }

    #if os(iOS)
    /// Keeps the pictures upright, however the phone is held.
    private func turn(_ connection: AVCaptureConnection, with camera: AVCaptureDevice) {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
        nonisolated(unsafe) let connection = connection
        let observation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]) {
            coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
        turning = (coordinator, observation)
    }
    #endif

    func captureOutput(_: AVCaptureOutput, didOutput sample: CMSampleBuffer, from _: AVCaptureConnection) {
        if let picture = CMSampleBufferGetImageBuffer(sample) { film?.take(picture) }
    }
}
