import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import ThreadPlayback

/// Sound at other speeds keeps to its picture: beeps a second apart land
/// where the speed puts them, every time. One at a time: with ten reading
/// files at once, AVFoundation stands still.
@Suite(.serialized) struct StretchTests {
    private static let busy = Atomic(false)

    /// A beep of a tenth of a second at the start of every second, over a
    /// quieter steady tone when `under` says how loud.
    static func beeps(seconds: Int, under: Float = 0) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "thread-beeps-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frames = 48000 * seconds
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            let wave = sin(Float(i % 48000) * 2 * .pi * 1000 / 48000)
            buffer.floatChannelData![0][i] = wave * (i % 48000 < 4800 ? 0.5 : under)
        }
        try file.write(from: buffer)
        return url
    }

    /// The left side of the whole mix.
    static func samples(_ sources: [SoundSource], from: Double = 0) throws -> [Float] {
        let reader = try #require(MixReader(sources, from: from))
        var out: [Float] = []
        while let piece = reader.next() {
            let all = MixReader.floats(in: piece.buffer)
            out += stride(from: 0, to: all.count, by: 2).map { all[$0] }
        }
        return out
    }

    /// When each beep begins, in seconds.
    static func onsets(_ samples: [Float], apart: Double) -> [Double] {
        var found: [Double] = [], quiet = Int.max / 2
        for (i, v) in samples.enumerated() {
            if abs(v) > 0.2 {
                if Double(quiet) > apart * 48000 { found.append(Double(i) / 48000) }
                quiet = 0
            } else {
                quiet += 1
            }
        }
        return found
    }

    @Test(arguments: [0.25, 0.33, 0.5, 0.8, 1.1, 1.25, 2, 4])
    func beepsLandOnTheirSeconds(speed: Double) throws {
        let url = try Self.beeps(seconds: 10)
        let out = try Self.samples([SoundSource(url: url, start: 0, sourceStart: 2, duration: 5.9 / speed, speed: speed)])
        let found = Self.onsets(out, apart: 0.5 / speed)
        #expect(found.count == 6)
        for (i, t) in found.enumerated() { #expect(abs(t - Double(i) / speed) < 0.025, "beep \(i) at \(t)") }
    }

    /// The bug: with the Mac busy, some came out as much as 0.18 s late.
    @Test func everyReadingIsTheSameOnABusyMac() throws {
        let url = try Self.beeps(seconds: 6)
        let sources = [0.5, 2].map { SoundSource(url: url, start: 0, sourceStart: 0, duration: 5 / $0, speed: $0) }
        let first = try sources.map { try Self.samples([$0]) }
        Self.busy.store(true, ordering: .relaxed)
        for _ in 0..<(ProcessInfo.processInfo.activeProcessorCount) {
            Thread.detachNewThread {
                var x = 1.0
                while Self.busy.load(ordering: .relaxed) { x = (x * 1.0000001).squareRoot() }
                _ = x
            }
        }
        defer { Self.busy.store(false, ordering: .relaxed) }
        for _ in 0..<8 {
            for (source, known) in zip(sources, first) { #expect(try Self.samples([source]) == known) }
        }
    }

    @Test func startingPartWayInKeepsTime() throws {
        let url = try Self.beeps(seconds: 10)
        let source = SoundSource(url: url, start: 1, sourceStart: 0, duration: 20, speed: 0.5)
        let found = Self.onsets(try Self.samples([source], from: 6.5), apart: 1)
        // Beeps are at 1, 3, 5, 7 and on.
        #expect(abs(try #require(found.first) - 0.5) < 0.025)
    }

    /// A slowed clip cut in two sounds as it did in one, with no dip.
    @Test(arguments: [0.5, 2])
    func aCutIsNotHeard(speed: Double) throws {
        let url = try MixReaderTests.tone("steady", level: 0.5, seconds: 8)
        let half = 1.5
        let out = try Self.samples([SoundSource(url: url, start: 0, sourceStart: 1, duration: half, speed: speed),
                                    SoundSource(url: url, start: half, sourceStart: 1 + half * speed, duration: half, speed: speed)])
        // Loudness in hundredths of a second, all the way through.
        for i in stride(from: 480, to: out.count - 960, by: 480) {
            let level = (out[i..<(i + 480)].reduce(0) { $0 + $1 * $1 } / 480).squareRoot()
            #expect(level > 0.28 && level < 0.42, "\(level) at \(Double(i) / 48000)")
        }
    }

    @Test func longClipsDoNotDrift() throws {
        let url = try Self.beeps(seconds: 120)
        let speed = 0.73
        let found = Self.onsets(try Self.samples([SoundSource(url: url, start: 0, sourceStart: 0, duration: 119.9 / speed, speed: speed)]), apart: 0.6)
        #expect(found.count == 120)
        #expect(abs(try #require(found.last) - 119 / speed) < 0.025)
    }

    @Test func backwardsKeepsTime() throws {
        let url = try Self.beeps(seconds: 10)
        let found = Self.onsets(try Self.samples([SoundSource(url: url, start: 0, sourceStart: 0, duration: 5, speed: 2, reversed: true)]), apart: 0.2)
        // The beep over 9 to 9.1 s is heard from 0.45 s.
        #expect(found.count == 10)
        #expect(abs(try #require(found.first) - 0.45) < 0.025)
    }

    /// The slowest a clip goes, slower than one time-stretch unit can.
    @Test func atAHundredthOfTheSpeed() throws {
        let url = try MixReaderTests.tone("crawl", level: 0.5, seconds: 2)
        let out = try Self.samples([SoundSource(url: url, start: 0, sourceStart: 1, duration: 10, speed: 0.01)])
        let level = (out[240_000..<288_000].reduce(0) { $0 + $1 * $1 } / 48000).squareRoot()
        #expect(out.count == 480_000)
        #expect(level > 0.2)
    }
}
