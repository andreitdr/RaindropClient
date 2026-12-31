import AVFoundation
import os
import SwiftUI

/// Somebody's camera, a share, or the person's own.
struct FeedView: View {
    let feed: UInt64
    var isMirrored = false
    /// Whether it fills its place, with what does not fit cut off, or is seen whole.
    var fills = true
    @Environment(AppModel.self) private var app

    var body: some View {
        FeedSurface(client: app.client, feed: feed, fills: fills)
            .scaleEffect(x: isMirrored ? -1 : 1)
            .id(feed)
    }
}

#if os(macOS)
private typealias PlatformView = NSView
private typealias Representable = NSViewRepresentable
#else
private typealias PlatformView = UIView
private typealias Representable = UIViewRepresentable
#endif

private struct FeedSurface: Representable {
    let client: Client
    let feed: UInt64
    let fills: Bool

    #if os(macOS)
    func makeNSView(context _: Context) -> FeedDrawingView { FeedDrawingView(client, feed, fills: fills) }
    func updateNSView(_: FeedDrawingView, context _: Context) {}
    static func dismantleNSView(_ view: FeedDrawingView, coordinator _: ()) { view.end() }
    #else
    func makeUIView(context _: Context) -> FeedDrawingView { FeedDrawingView(client, feed, fills: fills) }
    func updateUIView(_: FeedDrawingView, context _: Context) {}
    static func dismantleUIView(_ view: FeedDrawingView, coordinator _: ()) { view.end() }
    #endif
}

/// Draws a feed on a layer of the system's, which turns brightness and colour into what is seen without the processor.
private final class FeedDrawingView: PlatformView {
    private let client: Client
    private let feed: UInt64
    private let surface = AVSampleBufferDisplayLayer()
    private var drawing: FeedDrawing?
    /// Clockwise, in degrees.
    private var turned: CGFloat = 0

    init(_ client: Client, _ feed: UInt64, fills: Bool) {
        self.client = client
        self.feed = feed
        super.init(frame: .zero)
        surface.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        #if os(macOS)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(surface)
        #else
        layer.masksToBounds = true
        layer.addSublayer(surface)
        #endif
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("it is only made here") }

    func end() { drawing = nil }

    #if os(macOS)
    override func layout() {
        super.layout()
        place(scale: window?.backingScaleFactor ?? 2)
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        place(scale: traitCollection.displayScale)
    }
    #endif

    private func place(scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let isOnItsSide = Int(turned) % 180 != 0
        surface.setAffineTransform(.identity)
        surface.bounds = CGRect(
            x: 0, y: 0, width: isOnItsSide ? bounds.height : bounds.width, height: isOnItsSide ? bounds.width : bounds.height
        )
        surface.position = CGPoint(x: bounds.midX, y: bounds.midY)
        // The Mac counts angles the other way round.
        #if os(macOS)
        let way: CGFloat = -1
        #else
        let way: CGFloat = 1
        #endif
        surface.setAffineTransform(CGAffineTransform(rotationAngle: way * turned * .pi / 180))
        CATransaction.commit()
        let (width, height) = (UInt32(bounds.width * scale), UInt32(bounds.height * scale))
        guard width > 0, height > 0 else { return }
        if let drawing {
            drawing.resize(width: width, height: height)
        } else {
            let canvas = LayerCanvas(surface.sampleBufferRenderer) { [weak self] turned in
                Task { @MainActor in self?.turn(CGFloat(turned)) }
            }
            drawing = client.drawFeed(feed: feed, width: width, height: height, canvas: canvas)
        }
    }

    private func turn(_ turned: CGFloat) {
        self.turned = turned
        #if os(macOS)
        needsLayout = true
        #else
        setNeedsLayout()
        #endif
    }
}

/// Takes the pictures from the call engine's threads to the layer.
private final class LayerCanvas: FeedCanvas, @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    private let turn: @Sendable (UInt16) -> Void
    /// The engine brings one picture after the other.
    private var pool: CVPixelBufferPool?
    private var size = (width: 0, height: 0)
    private var turned: UInt16 = 0

    init(_ renderer: AVSampleBufferVideoRenderer, turn: @escaping @Sendable (UInt16) -> Void) {
        self.renderer = renderer
        self.turn = turn
    }

    func draw(picture: FeedPicture) {
        guard let buffer = copy(picture), let sample = sample(buffer) else { return }
        if picture.turned != turned {
            turned = picture.turned
            turn(turned)
        }
        // After the app was in the background.
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
    }

    private func copy(_ picture: FeedPicture) -> CVPixelBuffer? {
        let (width, height) = (Int(picture.width), Int(picture.height))
        if size != (width, height) {
            let look: [CFString: Any] = [
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, look as CFDictionary, &pool)
            size = (width, height)
        }
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let made,
              var from = UnsafeRawPointer(bitPattern: UInt(picture.address)),
              CVPixelBufferLockBaseAddress(made, []) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        let rows = [(width, height), ((width + 1) / 2 * 2, (height + 1) / 2)]
        for (plane, (row, count)) in rows.enumerated() {
            guard let to = CVPixelBufferGetBaseAddressOfPlane(made, plane) else { return nil }
            let stride = CVPixelBufferGetBytesPerRowOfPlane(made, plane)
            for line in 0 ..< count { memcpy(to + line * stride, from + line * row, row) }
            from += row * count
        }
        // What WebRTC's pictures are in.
        CVBufferSetAttachment(made, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
        return made
    }

    private func sample(_ buffer: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample
        )
        guard let sample, let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) else { return nil }
        // As soon as it is there: it is late already.
        let about = unsafeBitCast(CFArrayGetValueAtIndex(all, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(
            about, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
            Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
        )
        return sample
    }
}
