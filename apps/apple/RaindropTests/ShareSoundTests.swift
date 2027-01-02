#if os(macOS)
import AVFoundation
import os
@preconcurrency import ScreenCaptureKit
import XCTest

/// Whether the call is ever in what a Mac shares. This program plays a note as a call would, and another program one of
/// its own. Everybody in the room hears both, and the system wants to allow the recording first, so it only runs where it
/// is asked for: `TEST_RUNNER_RAINDROP_PLAYS=1 xcodebuild test …`.
final class ShareSoundTests: XCTestCase {
    private static let call = 440.0, film = 1000.0

    override func setUpWithError() throws {
        let isWanted = ProcessInfo.processInfo.environment["RAINDROP_PLAYS"] != nil
        try XCTSkipUnless(isWanted, "RAINDROP_PLAYS is not set")
    }

    func testAScreenHasWhatOthersPlayAndNeverTheCall() async throws {
        let engine = try Self.playsAsACall()
        defer { engine.stop() }
        let player = try Self.playsElsewhere()
        defer { player.terminate() }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let display = try XCTUnwrap(content.displays.first)
        let heard = try await Self.hears(SCContentFilter(display: display, excludingWindows: []))
        let film = Self.strength(heard, Self.film)
        XCTAssertGreaterThan(film, 0.01)
        XCTAssertLessThan(Self.strength(heard, Self.call), film / 100)
    }

    func testAWindowHasNothingThatAnotherAppPlays() async throws {
        let engine = try Self.playsAsACall()
        defer { engine.stop() }
        let player = try Self.playsElsewhere()
        defer { player.terminate() }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let finder = content.windows.first { $0.owningApplication?.bundleIdentifier == "com.apple.finder" }
        let heard = try await Self.hears(SCContentFilter(desktopIndependentWindow: XCTUnwrap(finder)))
        XCTAssertLessThan(Self.strength(heard, Self.film), 0.0005)
        XCTAssertLessThan(Self.strength(heard, Self.call), 0.0005)
    }

    private static func note(_ frequency: Double, seconds: Double) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let count = AVAudioFrameCount(seconds * 48000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        buffer.frameLength = count
        for side in 0 ..< 2 {
            let samples = try XCTUnwrap(buffer.floatChannelData)[side]
            // Quietly: somebody may wear headphones.
            for at in 0 ..< Int(count) { samples[at] = Float(sin(Double(at) * frequency * 2 * .pi / 48000) * 0.05) }
        }
        return buffer
    }

    private static func playsAsACall() throws -> AVAudioEngine {
        let engine = AVAudioEngine(), player = AVAudioPlayerNode(), note = try note(call, seconds: 1)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: note.format)
        try engine.start()
        player.scheduleBuffer(note, at: nil, options: .loops)
        player.play()
        return engine
    }

    private static func playsElsewhere() throws -> Process {
        let file = FileManager.default.temporaryDirectory.appending(path: "raindrop-note-\(UUID().uuidString).caf")
        let note = try note(film, seconds: 20)
        try AVAudioFile(forWriting: file, settings: note.format.settings).write(from: note)
        let player = Process()
        player.executableURL = URL(filePath: "/usr/bin/afplay")
        player.arguments = [file.path]
        player.terminationHandler = { _ in try? FileManager.default.removeItem(at: file) }
        try player.run()
        return player
    }

    /// Two seconds of the left side, taken with what the app takes a share with.
    private static func hears(_ filter: SCContentFilter) async throws -> [Float] {
        let wish = ScreenWish(id: nil, width: 640, height: 360, frameRate: 5, withSound: true)
        let settings = ScreenFilmer.settings(CGSize(width: 640, height: 360), wish)
        let ear = Ear()
        let stream = SCStream(filter: filter, configuration: settings, delegate: nil)
        try stream.addStreamOutput(ear, type: .audio, sampleHandlerQueue: DispatchQueue(label: "ear"))
        try await stream.startCapture()
        try await Task.sleep(for: .seconds(3))
        try await stream.stopCapture()
        return Array(ear.samples.withLock { $0 }.suffix(96000))
    }

    private final class Ear: NSObject, SCStreamOutput, Sendable {
        let samples = OSAllocatedUnfairLock(initialState: [Float]())

        func stream(_: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of _: SCStreamOutputType) {
            try? sample.withAudioBufferList { buffers, _ in
                let left = buffers.first.map { Array(UnsafeBufferPointer<Float>($0)) } ?? []
                samples.withLock { $0 += left }
            }
        }
    }

    /// How much of a frequency is in it: about 0.05 where it is played.
    private static func strength(_ samples: [Float], _ frequency: Double) -> Double {
        var (real, imaginary) = (0.0, 0.0)
        for (at, sample) in samples.enumerated() {
            let angle = Double(at) * frequency * 2 * .pi / 48000
            real += Double(sample) * cos(angle)
            imaginary += Double(sample) * sin(angle)
        }
        return samples.isEmpty ? 0 : 2 * (real * real + imaginary * imaginary).squareRoot() / Double(samples.count)
    }
}
#endif
