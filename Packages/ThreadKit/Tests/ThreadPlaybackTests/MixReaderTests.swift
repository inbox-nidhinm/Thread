import AVFoundation
import Foundation
import Testing
@testable import ThreadPlayback

/// The mix: levels, pan, the limiter, and starting part way in.
@Suite struct MixReaderTests {
    /// A mono tone, `seconds` long, at `level`.
    static func tone(_ name: String, level: Float, seconds: Double = 1) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "thread-mix-\(name)-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(48000 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) { buffer.floatChannelData![0][i] = level * sin(Float(i) * 2 * .pi * 440 / 48000) }
        try file.write(from: buffer)
        return url
    }

    func all(_ reader: MixReader) -> (pieces: [MixPiece], left: Float, right: Float, over: Bool) {
        var pieces: [MixPiece] = []
        while let p = reader.next() { pieces.append(p) }
        return (pieces, pieces.map(\.peaks.left).max() ?? 0, pieces.map(\.peaks.right).max() ?? 0, pieces.contains(where: \.over))
    }

    @Test func level() throws {
        let url = try Self.tone("a", level: 0.5)
        let reader = try #require(MixReader([SoundSource(url: url, start: 0, sourceStart: 0, duration: 1, gain: 0.5)], from: 0))
        let mix = all(reader)
        #expect(abs(mix.left - 0.25) < 0.01)
        #expect(abs(mix.right - 0.25) < 0.01)
        #expect(!mix.over)
        let total = mix.pieces.reduce(0) { $0 + $1.duration }
        #expect(abs(total - 1) < 0.001)
    }

    @Test func loudOverlapsAreHeld() throws {
        let a = try Self.tone("b", level: 0.8), b = try Self.tone("c", level: 0.8)
        let reader = try #require(MixReader([SoundSource(url: a, start: 0, sourceStart: 0, duration: 1),
                                             SoundSource(url: b, start: 0.5, sourceStart: 0, duration: 1)], from: 0))
        let mix = all(reader)
        #expect(mix.over)
        #expect(mix.left <= 0.892 && mix.left > 0.85)
        let total = mix.pieces.reduce(0) { $0 + $1.duration }
        #expect(abs(total - 1.5) < 0.001)
    }

    @Test func startingPartWayIn() throws {
        let url = try Self.tone("d", level: 0.5)
        let reader = try #require(MixReader([SoundSource(url: url, start: 2, sourceStart: 0, duration: 1)], from: 2.5))
        let mix = all(reader)
        #expect(abs(mix.pieces[0].time - 2.5) < 0.0001)
        #expect(abs(mix.pieces.reduce(0) { $0 + $1.duration } - 0.5) < 0.001)
        #expect(MixReader([SoundSource(url: url, start: 2, sourceStart: 0, duration: 1)], from: 3) == nil)
    }

    @Test func silenceBeforeAClip() throws {
        let url = try Self.tone("e", level: 0.5)
        let reader = try #require(MixReader([SoundSource(url: url, start: 1, sourceStart: 0, duration: 1)], from: 0))
        let first = try #require(reader.next())
        #expect(first.time == 0)
        #expect(first.peaks.left == 0)
    }
}

extension MixReaderTests {
    @Test func aSnippetIsShortAndFadesOut() throws {
        let url = try Self.tone("f", level: 0.5)
        let reader = try #require(MixReader([SoundSource(url: url, start: 0, sourceStart: 0, duration: 1)], from: 0.2, length: 0.08))
        let mix = all(reader)
        #expect(abs(mix.pieces.reduce(0) { $0 + $1.duration } - 0.08) < 0.001)
        let last = MixReader.floats(in: mix.pieces.last!.buffer)
        #expect(abs(last[last.count - 2]) < 0.01)
    }

    /// A tone whose level rises from 0 to 1 over its length, so where a
    /// piece of it came from shows in how loud it is.
    static func ramp(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "thread-mix-ramp-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = AVAudioFrameCount(48000 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            buffer.floatChannelData![0][i] = 0.8 * Float(i) / Float(frames) * sin(Float(i) * 2 * .pi * 440 / 48000)
        }
        try file.write(from: buffer)
        return url
    }

    @Test func atDoubleSpeedTheSoundIsHalfAsLong() throws {
        let url = try Self.tone("speed", level: 0.5, seconds: 2)
        let reader = try #require(MixReader([SoundSource(url: url, start: 0, sourceStart: 0, duration: 1, speed: 2)], from: 0))
        let mix = all(reader)
        let total = mix.pieces.reduce(0) { $0 + $1.duration }
        #expect(abs(total - 1) < 0.01)
        // Still heard at its level: stretched, not silent.
        #expect(abs(mix.left - 0.5) < 0.05)
    }

    @Test func reversedPlaysTheEndFirst() throws {
        let url = try Self.ramp(seconds: 1)
        let reader = try #require(MixReader([SoundSource(url: url, start: 0, sourceStart: 0, duration: 1, reversed: true)], from: 0))
        let mix = all(reader)
        // The first piece is the loud end of the ramp, the last the quiet start.
        #expect(mix.pieces.first!.peaks.left > 0.6)
        #expect(mix.pieces.last!.peaks.left < 0.2)
    }

    @Test func fadesRiseAndFall() throws {
        let url = try Self.tone("fade", level: 0.5, seconds: 2)
        let reader = try #require(MixReader([SoundSource(url: url, start: 0, sourceStart: 0, duration: 2, fadeIn: 0.5, fadeOut: 0.5)],
                                            from: 0))
        let pieces = all(reader).pieces
        func level(at seconds: Double) -> Float { pieces.first { $0.time <= seconds && seconds < $0.time + $0.duration }!.peaks.left }
        #expect(level(at: 0.01) < 0.1)
        #expect(abs(level(at: 1) - 0.5) < 0.02)
        #expect(level(at: 1.97) < 0.15)
    }
}
