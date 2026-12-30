import ImageIO
import SwiftUI

extension CGImage {
    /// The first picture in `data`, no larger than asked for.
    static func from(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    fileprivate static func from(_ source: CGImageSource, longestEdge: CGFloat) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // As the camera was held.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A picture that is read from the disk, away from the thread that draws. One that moves does.
struct DiskPicture: View {
    let path: String
    /// In pixels. Nothing larger is kept in memory.
    let longestEdge: CGFloat
    /// Whether it covers its place, or all of it is seen.
    var fills = false
    @State private var picture: CGImage?

    var body: some View {
        Color.clear
            .overlay {
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: fills ? .fill : .fit)
                }
            }
            .clipped()
            .task(id: path) {
                let (path, edge) = (path, longestEdge)
                let read = Task.detached(priority: .userInitiated) { () -> (CGImage?, Bool) in
                    let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil)
                    return (source.flatMap { CGImage.from($0, longestEdge: edge) }, source.map(CGImageSourceGetCount) ?? 0 > 1)
                }
                let (first, moves) = await read.value
                guard !Task.isCancelled else { return }
                picture = first
                if moves { for await frame in frames(of: path) { picture = frame } }
            }
    }

    /// Each picture of one that moves, when it is time for it, until nobody looks.
    private func frames(of path: String) -> AsyncStream<CGImage> {
        AsyncStream { frames in
            let ended = Ended()
            frames.onTermination = { _ in ended.set() }
            CGAnimateImageAtURLWithBlock(URL(filePath: path) as CFURL, nil) { _, frame, stop in
                if ended.isSet { stop.pointee = true } else { frames.yield(frame) }
            }
        }
    }
}

private final class Ended: @unchecked Sendable {
    private let lock = NSLock()
    private var isIt = false

    var isSet: Bool { lock.withLock { isIt } }
    func set() { lock.withLock { isIt = true } }
}

extension View {
    /// Shows a picture over the whole window.
    func showsPicture(_ viewer: Viewer?, close: @escaping () -> Void) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: Binding { viewer != nil } set: { if !$0 { close() } }) {
            if let viewer { PictureViewer(viewer: viewer, close: close) }
        }
        #else
        sheet(isPresented: Binding { viewer != nil } set: { if !$0 { close() } }) {
            if let viewer {
                PictureViewer(viewer: viewer, close: close)
                    .frame(minWidth: 480, idealWidth: 1000, minHeight: 360, idealHeight: 680)
            }
        }
        #endif
    }
}

private struct PictureViewer: View {
    let viewer: Viewer
    let close: () -> Void
    @State private var zoom: CGFloat = 1
    @State private var place = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    var body: some View {
        DiskPicture(path: viewer.path, longestEdge: 4096)
            .scaleEffect(min(8, max(1, zoom * pinch)))
            .offset(x: place.width + drag.width, y: place.height + drag.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                MagnifyGesture()
                    .updating($pinch) { now, pinch, _ in pinch = now.magnification }
                    .onEnded { end in
                        zoom = min(8, max(1, zoom * end.magnification))
                        if zoom == 1 { place = .zero }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .updating($drag) { now, drag, _ in if zoom > 1 { drag = now.translation } }
                    .onEnded { end in
                        guard zoom > 1 else { return }
                        place.width += end.translation.width
                        place.height += end.translation.height
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.settle) {
                    zoom = zoom > 1 ? 1 : 2.5
                    place = .zero
                }
            }
            .clipped()
            .background { Color.black.ignoresSafeArea() }
            .accessibilityLabel(viewer.name)
            .overlay(alignment: .topTrailing) {
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 18))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.4), in: .circle)
                    .contentShape(.circle)
                    .keyboardShortcut(.cancelAction)
                    .padding(Gap.s)
            }
    }
}
