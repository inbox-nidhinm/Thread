import AVFoundation
import Foundation
import Synchronization
import Testing
@testable import ThreadPlayback

/// The pieces heard while the playhead is moved by hand.
@Suite struct ScrubSoundTests {
    private final class Heard: Sendable {
        let lengths = Mutex<[Int]>([])
        func add(_ buffer: AVAudioPCMBuffer) {
            let frames = Int(buffer.frameLength)
            lengths.withLock { $0.append(frames) }
        }
        var count: Int { lengths.withLock { $0.count } }
    }

    @Test func aPieceIsTheMixThere() throws {
        let url = try MixReaderTests.tone("scrub-a", level: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let sources = [SoundSource(url: url, start: 1, sourceStart: 0, duration: 1)]
        let piece = try #require(ScrubSound.piece(sources, at: 1.5))
        #expect(piece.frameLength == AVAudioFrameCount(ScrubSound.length * MixReader.rate))
        let left = UnsafeBufferPointer(start: piece.floatChannelData![0], count: Int(piece.frameLength))
        #expect(abs((left.map(abs).max() ?? 0) - 0.5) < 0.01)
        // Faded at both ends, so nothing clicks.
        #expect(abs(left.first!) < 0.01 && abs(left.last!) < 0.01)
        #expect(ScrubSound.piece(sources, at: 0.2) == nil)
        #expect(ScrubSound.piece(sources, at: 2.5) == nil)
    }

    /// A fast scrub is never waited for, and is heard where it has got to.
    @Test func movesNeverWait() async throws {
        let url = try MixReaderTests.tone("scrub-b", level: 0.5, seconds: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        let sources = [SoundSource(url: url, start: 0, sourceStart: 0, duration: 4)]
        let heard = Heard()
        let scrub = ScrubSound(play: heard.add)
        let began = ContinuousClock.now
        for i in 0..<300 { scrub.move(to: Double(i) / 100, in: sources) }
        #expect(ContinuousClock.now - began < .milliseconds(100))
        for _ in 0..<200 where heard.count == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(400))
        // The first, perhaps, and the last: not three hundred.
        #expect((1...3).contains(heard.count))
        // Moved again, it is heard again.
        let before = heard.count
        scrub.move(to: 1, in: sources)
        for _ in 0..<200 where heard.count == before { try await Task.sleep(for: .milliseconds(10)) }
        #expect(heard.count == before + 1)
    }

    @Test func stoppingDropsWhatWaits() async throws {
        let url = try MixReaderTests.tone("scrub-c", level: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let sources = [SoundSource(url: url, start: 0, sourceStart: 0, duration: 1)]
        let heard = Heard(), halts = Mutex(0)
        let scrub = ScrubSound(play: heard.add, halt: { halts.withLock { $0 += 1 } })
        scrub.move(to: 0.2, in: sources)
        for _ in 0..<200 where heard.count == 0 { try await Task.sleep(for: .milliseconds(10)) }
        scrub.move(to: 0.5, in: sources)
        scrub.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(heard.count == 1)
        #expect(halts.withLock { $0 } == 1)
    }
}
