import AVFoundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// What a call needs of the system: the camera, the screen, and room for its sound.
final class AppleCalls: CallSystem {
    private let camera = CameraFilmer()
    private let screen = ScreenFilmer()
    #if os(iOS)
    private let sound = CallSound()
    #endif

    /// It is part of the app.
    func loadEngine() {}

    func cameras() async -> [SystemCamera] { CameraFilmer.cameras }

    func startCamera(wanted: CameraWish, film: CallFilm) async throws { try await camera.start(wanted, film) }

    func stopCamera() async { await camera.stop() }

    func screens() async throws -> [SystemScreen]? { try await screen.screens() }

    func prepareScreen(withSound: Bool) async -> Bool { await screen.prepare(withSound: withSound) }

    func startScreen(wanted: ScreenWish, film: CallFilm) async throws -> ScreenBegun {
        let begun = try await screen.start(wanted, film)
        #if os(iOS)
        sound.setShared(begun.hasSound)
        #endif
        return begun
    }

    func setScreenSound(on: Bool) async -> Bool {
        let hasSound = await screen.setSound(on)
        #if os(iOS)
        sound.setShared(hasSound)
        #endif
        return hasSound
    }

    func noScreenSound() -> WithoutSound? { screen.noSound }

    #if os(macOS)
    func browsers() -> [SystemBrowser] {
        guard let page = URL(string: "https://raindrop.invalid") else { return [] }
        return NSWorkspace.shared.urlsForApplications(toOpen: page).map { app in
            SystemBrowser(name: FileManager.default.displayName(atPath: app.path), path: app.path)
        }
    }

    func openPage(path: String, url: String) throws {
        guard let url = URL(string: url) else { throw PlatformError.failed("it is no address") }
        let app = URL(filePath: path)
        // Whoever asks is told when the page is there, or that it did not come.
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    #else
    func browsers() -> [SystemBrowser] { [] }

    func openPage(path _: String, url _: String) throws { throw PlatformError.failed("a phone shares no tabs") }
    #endif

    func stopScreen() async {
        #if os(iOS)
        sound.setShared(false)
        #endif
        await screen.stop()
    }

    func beginSound(isLoud: Bool) async -> Bool {
        let mayBeHeard = await AVCaptureDevice.requestAccess(for: .audio)
        #if os(iOS)
        sound.begin(isLoud: isLoud)
        #endif
        return mayBeHeard
    }

    func setLoud(isLoud: Bool) {
        #if os(iOS)
        sound.setLoud(isLoud)
        #endif
    }

    func endSound() {
        #if os(iOS)
        sound.end()
        #endif
    }
}

extension PlatformError {
    static func failed(_ reason: String) -> PlatformError { .Failed(reason: reason) }
}

extension CallFilm {
    /// Hands on a picture of brightness and colour apart, or of four bytes with blue first.
    func take(_ picture: CVPixelBuffer) {
        guard CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        let format: PictureFormat, planes: [PicturePlane]
        if CVPixelBufferIsPlanar(picture) {
            format = .nv12
            planes = (0 ..< CVPixelBufferGetPlaneCount(picture)).map {
                plane(CVPixelBufferGetBaseAddressOfPlane(picture, $0), CVPixelBufferGetBytesPerRowOfPlane(picture, $0))
            }
        } else {
            format = .bgra
            planes = [plane(CVPixelBufferGetBaseAddress(picture), CVPixelBufferGetBytesPerRow(picture))]
        }
        take(
            width: UInt32(CVPixelBufferGetWidth(picture)), height: UInt32(CVPixelBufferGetHeight(picture)),
            format: format, planes: planes
        )
    }

    /// How often a second a share's sound is measured.
    static let soundRate = 48000

    /// Hands on sound as the system wrote it, if it is in any of the ways that it writes it.
    func hear(_ sample: CMSampleBuffer) {
        guard let about = sample.formatDescription?.audioStreamBasicDescription,
              Int(about.mSampleRate) == Self.soundRate, about.mFormatFlags & kAudioFormatFlagIsBigEndian == 0
        else { return }
        let isFloat = about.mFormatFlags & kAudioFormatFlagIsFloat != 0
        guard about.mBitsPerChannel == (isFloat ? 32 : 16) else { return }
        try? sample.withAudioBufferList { buffers, _ in
            hear(
                frames: UInt32(sample.numSamples), channelCount: about.mChannelsPerFrame, format: isFloat ? .float : .whole,
                channels: buffers.map { UInt64(UInt(bitPattern: $0.mData)) }
            )
        }
    }

    private func plane(_ start: UnsafeMutableRawPointer?, _ stride: Int) -> PicturePlane {
        PicturePlane(address: UInt64(UInt(bitPattern: start)), stride: UInt32(stride))
    }
}
