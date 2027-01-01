@preconcurrency import AVFoundation
import SwiftUI

/// What the camera sees, square, telling of each code in it once.
struct ScannerView: View {
    /// What to say when there is no camera, or the person does not let the app use it.
    let without: String
    let found: (String) -> Void
    @State private var camera: ScanningCamera?
    @State private var isRefused = false
    @Environment(\.colors) private var colors

    var body: some View {
        ZStack {
            colors.field
            if let camera {
                CameraPreview(session: camera.session)
            } else if isRefused {
                Text(without).type(.body).multilineTextAlignment(.center).padding(Gap.xl)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: 360)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(.rect(cornerRadius: Corner.card))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .task {
            let isAllowed = await AVCaptureDevice.requestAccess(for: .video)
            guard isAllowed, let camera = ScanningCamera(found: found) else { return isRefused = true }
            self.camera = camera
            await camera.start()
        }
        .onDisappear { [camera] in camera?.stop() }
    }
}

/// The camera, for as long as codes are looked for.
@MainActor
private final class ScanningCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    private let found: (String) -> Void
    private var last: String?
    /// Starting and stopping take a moment, in which nothing would be drawn.
    private let queue = DispatchQueue(label: "com.raindrop.scanner")

    init?(found: @escaping (String) -> Void) {
        self.found = found
        super.init()
        let output = AVCaptureMetadataOutput()
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output)
        else { return nil }
        session.addInput(input)
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return nil }
        output.metadataObjectTypes = [.qr]
        output.setMetadataObjectsDelegate(self, queue: .main)
    }

    func start() async {
        await withCheckedContinuation { waiting in
            queue.async { [session] in
                session.startRunning()
                waiting.resume()
            }
        }
    }

    func stop() {
        queue.async { [session] in session.stopRunning() }
    }

    nonisolated func metadataOutput(
        _: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from _: AVCaptureConnection
    ) {
        let texts = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        MainActor.assumeIsolated {
            for text in texts where text != last {
                last = text
                found(text)
            }
        }
    }
}

#if os(macOS)
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer = preview
        view.wantsLayer = true
        return view
    }

    func updateNSView(_: NSView, context: Context) {}
}
#else
private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let preview = view.layer as? AVCaptureVideoPreviewLayer
        preview?.session = session
        preview?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_: Preview, context: Context) {}
}
#endif
