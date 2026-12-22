import AVFoundation
import CoreVideo
import Foundation
import Testing
@testable import ThreadPlayback

/// Writes a small movie whose frames are numbered by their brightness, at
/// 25 frames a second, and reads it back.
@Suite struct FrameCacheTests {
    static let rate: Int32 = 25

    static func makeMovie(seconds: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "frames-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 50],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for i in 0..<(seconds * Int(rate)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            let frame = buffer!
            CVPixelBufferLockBaseAddress(frame, [])
            memset(CVPixelBufferGetBaseAddress(frame), Int32(i * 2 % 256), CVPixelBufferGetDataSize(frame))
            CVPixelBufferUnlockBaseAddress(frame, [])
            adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: rate))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    @Test func readsOneSecondOfFrames() async throws {
        let url = try await Self.makeMovie(seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let frames = try #require(await FrameCache.read(url, second: 1))
        #expect(frames.count == Int(Self.rate))
        #expect(abs(frames.first!.time - 1) < 1e-6)
        #expect(frames.allSatisfy { $0.time >= 1 && $0.time < 2 })
        // Past the end: nothing, not a failure.
        #expect(await FrameCache.read(url, second: 5)?.isEmpty == true)
    }

    @Test func findsFramesBackwardsOnceRead() async throws {
        let url = try await Self.makeMovie(seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = FrameCache(budget: 1 << 30)
        // Asked backwards, as scrubbing back from the end does.
        for second in [2.5, 1.5, 0.5] { #expect(cache.frame(url, at: second) == nil) }
        for _ in 0..<400 where !(cache.has(url, at: 0.5) && cache.has(url, at: 1.5) && cache.has(url, at: 2.5)) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let frame = try #require(cache.frame(url, at: 1.5))
        #expect(abs(frame.time - 1.48) < 1e-6)
        #expect(cache.frame(url, at: 0)?.time == 0)
    }

    @Test func keepsWithinItsBudget() async throws {
        let url = try await Self.makeMovie(seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let one = try #require(await FrameCache.read(url, second: 0))
        let perSecond = one.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) }
        let cache = FrameCache(budget: perSecond * 2)
        for second in 0..<3 {
            cache.prefetch(url, at: Double(second))
            for _ in 0..<400 where !cache.has(url, at: Double(second)) { try await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(cache.bytesKept <= perSecond * 2)
        // The newest second is kept; the oldest went.
        #expect(cache.has(url, at: 2.0))
        #expect(!cache.has(url, at: 0.0))
    }

    /// Waits for the seconds asked for to come in.
    static func wait(_ cache: FrameCache, _ url: URL, _ seconds: [Double]) async throws {
        for _ in 0..<400 where !seconds.allSatisfy({ cache.has(url, at: $0) }) { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func keepsOnlyTheFilesAskedFor() async throws {
        let a = try await Self.makeMovie(seconds: 1), b = try await Self.makeMovie(seconds: 1)
        defer { for url in [a, b] { try? FileManager.default.removeItem(at: url) } }
        let cache = FrameCache(budget: 1 << 30)
        cache.prefetch(a, at: 0)
        cache.prefetch(b, at: 0)
        try await Self.wait(cache, a, [0])
        try await Self.wait(cache, b, [0])
        let both = cache.bytesKept
        cache.keep(only: [b])
        #expect(!cache.has(a, at: 0) && cache.has(b, at: 0))
        #expect(cache.bytesKept > 0 && cache.bytesKept < both)
        cache.keep(only: [])
        #expect(cache.bytesKept == 0)
        // Asked for again, it is read again.
        #expect(cache.frame(a, at: 0) == nil)
        try await Self.wait(cache, a, [0])
        #expect(cache.frame(a, at: 0) != nil)
    }

    /// A second still being read as its project closes is not kept.
    @Test func dropsWhatWasBeingRead() async throws {
        let url = try await Self.makeMovie(seconds: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = FrameCache(budget: 1 << 30)
        cache.prefetch(url, at: 0)
        cache.keep(only: [])
        try await Task.sleep(for: .milliseconds(800))
        #expect(cache.bytesKept == 0)
        // Asked for again before it is in, it is wanted after all.
        cache.prefetch(url, at: 1)
        cache.keep(only: [])
        cache.prefetch(url, at: 1)
        try await Self.wait(cache, url, [1])
        #expect(cache.has(url, at: 1))
    }

    @Test func trimsTheLeastRecentlyShown() async throws {
        let url = try await Self.makeMovie(seconds: 3)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = FrameCache(budget: 1 << 30)
        for second in 0..<3 {
            cache.prefetch(url, at: Double(second))
            try await Self.wait(cache, url, [Double(second)])
        }
        _ = cache.frame(url, at: 0)
        cache.trim(to: cache.bytesKept / 2)
        #expect(cache.has(url, at: 0) && !cache.has(url, at: 1))
        cache.trim(to: 0)
        #expect(cache.bytesKept == 0)
    }

    /// A frame asked for is there before the whole of its second is.
    @Test func showsAFrameBeforeItsSecondIsWhole() async throws {
        let url = try await Self.makeMovie(seconds: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        // The reading itself: each frame handed over in order, and stopped
        // when no more are wanted.
        var times: [Double] = []
        _ = await FrameCache.read(url, second: 0) { frame, _ in
            times.append(frame.time)
            return times.count < 5
        }
        #expect(times.count == 5)
        #expect(times == times.sorted())
        // Whatever is handed out is the frame showing then, never an
        // earlier one standing in for it.
        let cache = FrameCache(budget: 1 << 30)
        for _ in 0..<4000 {
            if let frame = cache.frame(url, at: 0.5) {
                #expect(abs(frame.time - 0.48) < 1e-6)
                break
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        try await Self.wait(cache, url, [0])
        #expect(cache.frame(url, at: 0.99).map { abs($0.time - 0.96) < 1e-6 } == true)
    }

    /// Jumping about quickly ends with the last place asked for, and what
    /// was stopped on the way can be asked for again.
    @Test func jumpsEndWhereAsked() async throws {
        let url = try await Self.makeMovie(seconds: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = FrameCache(budget: 1 << 30)
        for second in [0.5, 4.5, 1.5, 5.5, 2.5] {
            _ = cache.frame(url, at: second)
            try await Task.sleep(for: .milliseconds(15))
        }
        try await Self.wait(cache, url, [2])
        #expect(cache.frame(url, at: 2.5).map { abs($0.time - 2.48) < 1e-6 } == true)
        for second in [0.5, 4.5, 1.5, 5.5] {
            _ = cache.frame(url, at: second)
            try await Self.wait(cache, url, [second])
            #expect(cache.frame(url, at: second) != nil)
        }
        // What is kept is counted right after all that stopping.
        cache.keep(only: [])
        #expect(cache.bytesKept == 0)
    }

    /// Read from a frame part way in, then what is before it: the second
    /// ends up the same as one read from its top.
    @Test func aSecondReadInTwoPartsIsWhole() async throws {
        let url = try await Self.makeMovie(seconds: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        let tail = try #require(await FrameCache.read(url, second: 1, from: 1.55))
        #expect(tail.first.map { $0.time <= 1.55 && $0.time > 1.5 } == true)
        let cache = FrameCache(budget: 1 << 30)
        #expect(cache.frame(url, at: 1.6) == nil)
        try await Self.wait(cache, url, [1])
        for i in 0..<Int(Self.rate) {
            let time = 1 + Double(i) / Double(Self.rate)
            #expect(cache.frame(url, at: time + 0.01).map { abs($0.time - time) < 1e-6 } == true)
        }
        let whole = try #require(await FrameCache.read(url, second: 1))
        #expect(cache.bytesKept == whole.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) })
    }

    /// Past a file's end there is nothing, whichever way it is reached.
    @Test func aJumpPastTheEndFindsNothing() async throws {
        let url = try await Self.makeMovie(seconds: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = FrameCache(budget: 1 << 30)
        _ = cache.frame(url, at: 3.5)
        try await Self.wait(cache, url, [3])
        #expect(cache.has(url, at: 3) && cache.frame(url, at: 3.5) == nil && cache.bytesKept == 0)
    }
}
