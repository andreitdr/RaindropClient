import AVKit
import SwiftUI

/// The files of a message, or of a report.
struct FilesView: View {
    let files: [FileRow]
    let shelf: FileShelf

    var body: some View {
        FlowLayout {
            ForEach(files, id: \.id) { file in
                switch file.look {
                case .card, .sending: FileCard(file: file, shelf: shelf)
                case let .image(width, height):
                    PictureFile(file: file, shelf: shelf).framed(width, height)
                case let .video(width, height):
                    VideoFile(file: file, shelf: shelf).framed(width, height)
                case .sound: SoundFile(file: file, shelf: shelf)
                }
            }
        }
    }
}

private extension View {
    /// As large as this, or in the same proportions as large as there is room for.
    func framed(_ width: Float, _ height: Float) -> some View {
        aspectRatio(CGFloat(width / height), contentMode: .fit).frame(maxWidth: CGFloat(width)).modifier(Framed())
    }

    /// As wide as a card may be, or as the message is.
    func carded() -> some View { modifier(Carded()) }
}

private struct Framed: ViewModifier {
    @Environment(\.colors) private var colors

    func body(content: Content) -> some View {
        content.background(colors.field).clipShape(.rect(cornerRadius: Corner.control))
    }
}

private struct Carded: ViewModifier {
    @Environment(\.colors) private var colors

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: 380, alignment: .leading)
            .background(colors.raised, in: .rect(cornerRadius: Corner.card))
            .overlay { RoundedRectangle(cornerRadius: Corner.card).strokeBorder(colors.hairline) }
    }
}

private struct FileCard: View {
    let file: FileRow
    let shelf: FileShelf
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.m) {
            Image(systemName: file.icon.symbol)
                .font(.system(size: 18))
                .foregroundStyle(file.look == .sending ? colors.muted : colors.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: file.look == .sending ? 6 : 0) {
                Text(file.name).type(.body).lineLimit(1).truncationMode(.middle)
                if file.look == .sending, case let .loading(progress) = file.state {
                    ProgressView(value: progress).progressViewStyle(.linear)
                }
                Text(file.detail).type(.labelSmall).foregroundStyle(colors.muted)
                if let warning = file.warning {
                    Text(warning).type(.labelSmall).foregroundStyle(colors.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if file.look != .sending, case let .loading(progress) = file.state {
                Loading(progress: progress).frame(width: 20, height: 20).padding(Gap.m)
            } else if file.canSave {
                SymbolButton(symbol: PageIcon.save.symbol, label: "Save") { shelf.save(id: file.id) }
            }
        }
        .padding(EdgeInsets(top: Gap.s, leading: Gap.m, bottom: Gap.s, trailing: Gap.xs))
        .frame(minHeight: 52)
        .carded()
    }
}

/// How much is here, or that it is on its way.
private struct Loading: View {
    let progress: Float?
    @Environment(\.colors) private var colors

    var body: some View {
        if let progress {
            Circle().stroke(colors.hairline, lineWidth: 2.5)
                .overlay {
                    Circle().trim(from: 0, to: CGFloat(progress))
                        .stroke(colors.accent, style: .init(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .accessibilityLabel("Loading")
                .accessibilityValue("\(Int(progress * 100)) percent")
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

/// What a file's sender made of it, until the file itself is here.
private struct Thumbnail: View {
    let file: FileRow
    let shelf: FileShelf

    /// By what the core calls them.
    @MainActor private static let known = NSCache<NSString, CGImage>()

    var body: some View {
        if let picture { Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fill) }
    }

    private var picture: CGImage? {
        guard let id = file.thumbnail else { return nil }
        if let known = Self.known.object(forKey: id as NSString) { return known }
        guard let picture = shelf.thumbnail(id: id).flatMap(CGImage.from) else { return nil }
        Self.known.setObject(picture, forKey: id as NSString)
        return picture
    }
}

/// Over a file that is not here: how large it is, how far it is, or why it did not come.
private struct LoadOverlay: View {
    let file: FileRow
    @Environment(\.colors) private var colors

    var body: some View {
        VStack(spacing: Gap.xs) {
            switch file.state {
            case let .loading(progress): Loading(progress: progress).frame(width: 32, height: 32)
            case let .failed(text):
                Image(systemName: PageIcon.error.symbol).foregroundStyle(colors.error)
                Text(text).type(.bodySmall).multilineTextAlignment(.center)
            case .waiting, .ready:
                Image(systemName: file.icon.symbol).font(.system(size: 28))
                Text(file.detail).type(.bodySmall)
            }
        }
        .padding(Gap.m)
        .background(colors.chat.opacity(0.75), in: .rect(cornerRadius: Corner.card))
        .padding(Gap.s)
    }
}

private struct PictureFile: View {
    let file: FileRow
    let shelf: FileShelf

    var body: some View {
        Button { shelf.show(id: file.id) } label: {
            ZStack {
                if case let .ready(path) = file.state {
                    DiskPicture(path: path, longestEdge: 1080, fills: true)
                } else {
                    Color.clear.overlay { Thumbnail(file: file, shelf: shelf) }
                    LoadOverlay(file: file)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(file.name)
        .accessibilityLabel(file.name)
    }
}

/// The system's own player, with its buttons.
struct MoviePlayer: View {
    let player: AVPlayer

    var body: some View { VideoPlayer(player: player) }
}

private struct VideoFile: View {
    let file: FileRow
    let shelf: FileShelf
    /// The person has asked for it, which may be before it is here.
    @State private var isWanted = false
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if let player {
                MoviePlayer(player: player)
            } else {
                Button {
                    isWanted = true
                    shelf.load(id: file.id)
                } label: {
                    still
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
                .accessibilityLabel("Play \(file.name)")
            }
        }
        .onChange(of: readyPath, initial: true) { play() }
        .onChange(of: isWanted) { play() }
        .onDisappear { player?.pause() }
    }

    private var still: some View {
        Color.clear
            .overlay { Thumbnail(file: file, shelf: shelf) }
            .overlay {
                switch file.state {
                case .loading, .failed: LoadOverlay(file: file)
                case .waiting, .ready:
                    Image(systemName: "play.circle.fill").font(.system(size: 52)).foregroundStyle(.white).shadow(radius: 4)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(file.detail).type(.bodySmall).foregroundStyle(.white).shadow(radius: 3)
                    .padding(.horizontal, Gap.s).padding(.bottom, 6)
            }
            .contentShape(.rect)
    }

    private var isLoading: Bool { if case .loading = file.state { true } else { false } }

    private var readyPath: String? { if case let .ready(path) = file.state { path } else { nil } }

    private func play() {
        guard isWanted, player == nil, let readyPath else { return }
        player = AVPlayer(url: URL(filePath: readyPath))
        player?.play()
    }
}

private struct SoundFile: View {
    let file: FileRow
    let shelf: FileShelf
    @State private var isWanted = false
    @State private var sound = Sound()
    @Environment(\.colors) private var colors

    var body: some View {
        HStack(spacing: Gap.xs) {
            if case let .loading(progress) = file.state {
                Loading(progress: progress).frame(width: 24, height: 24).padding(Gap.m)
            } else {
                SymbolButton(
                    symbol: (sound.isPlaying ? PageIcon.pause : .play).symbol, label: sound.isPlaying ? "Pause" : "Play",
                    size: 20, room: 48, press: toggle
                )
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(file.name).type(.body).lineLimit(1).truncationMode(.middle)
                if case let .failed(text) = file.state {
                    Text(text).type(.bodySmall).foregroundStyle(colors.error)
                } else {
                    PositionBar(position: sound.position, length: length, seek: sound.seek)
                        .disabled(!sound.isOpen || length == 0)
                }
            }
            Text(length > 0 ? "\(clock(sound.position)) / \(clock(length))" : file.detail)
                .type(.labelSmall).monospacedDigit().foregroundStyle(colors.muted)
        }
        .padding(EdgeInsets(top: Gap.xs, leading: Gap.xs, bottom: Gap.xs, trailing: Gap.m))
        .carded()
        .onChange(of: readyPath, initial: true) { open() }
        .onDisappear { sound.pause() }
    }

    private var length: Double { sound.length > 0 ? sound.length : Double(file.durationMs ?? 0) / 1000 }

    private var readyPath: String? { if case let .ready(path) = file.state { path } else { nil } }

    private func toggle() {
        if sound.isOpen { return sound.toggle() }
        isWanted = true
        if readyPath == nil { shelf.load(id: file.id) } else { open() }
    }

    private func open() {
        guard isWanted, !sound.isOpen, let readyPath else { return }
        sound.open(URL(filePath: readyPath))
    }

    private func clock(_ seconds: Double) -> String {
        let whole = Duration.seconds(Int(seconds))
        return whole.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// How far a sound is, and a handle to go elsewhere in it.
private struct PositionBar: View {
    let position: Double
    let length: Double
    let seek: (Double) -> Void
    @Environment(\.colors) private var colors
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        GeometryReader { space in
            let width = max(space.size.width - 10, 1)
            let part = length > 0 ? min(1, position / length) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(colors.hairline).frame(height: 4)
                Capsule().fill(colors.accent).frame(width: 5 + width * part, height: 4)
                Circle().fill(isEnabled ? colors.accent : colors.muted).frame(width: 10, height: 10).offset(x: width * part)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { seek(min(1, max(0, ($0.location.x - 5) / width)) * length) })
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(Int(position)) of \(Int(length)) seconds")
        .accessibilityAdjustableAction { seek(min(length, max(0, position + ($0 == .increment ? 5 : -5)))) }
    }
}

/// A sound that is played in the conversation.
@MainActor @Observable
private final class Sound {
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var length: Double = 0
    private var player: AVPlayer?
    @ObservationIgnored private var watching: [Any] = []

    var isOpen: Bool { player != nil }

    func open(_ file: URL) {
        let player = AVPlayer(url: file)
        self.player = player
        let every = CMTime(value: 1, timescale: 5)
        watching.append(player.addPeriodicTimeObserver(forInterval: every, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.position = time.seconds }
        })
        watching.append(player.observe(\.timeControlStatus) { [weak self] player, _ in
            let isPlaying = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = isPlaying }
        })
        Task {
            if let length = try? await player.currentItem?.asset.load(.duration).seconds, length.isFinite {
                self.length = length
            }
        }
        player.play()
    }

    func toggle() {
        guard let player else { return }
        if isPlaying { return player.pause() }
        // From the start again once it is over.
        if length > 0, position >= length - 0.1 { seek(to: 0) }
        player.play()
    }

    func pause() { player?.pause() }

    func seek(to position: Double) {
        self.position = position
        player?.seek(to: CMTime(seconds: position, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
