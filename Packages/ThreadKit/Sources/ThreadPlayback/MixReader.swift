import AVFoundation
import CoreMedia
import Foundation
import MotionSound

/// One clip's sound as the mix hears it: a stretch of a file placed in the
/// sequence, at a level. Times in seconds.
public struct SoundSource: Sendable, Equatable {
    public var url: URL
    public var start: Double
    public var sourceStart: Double
    public var duration: Double
    /// A factor: 1 as the file has it, 0 silent.
    public var gain: Float
    /// How fast the file plays (its pitch kept), and whether backwards.
    public var speed: Double
    public var reversed: Bool
    /// Seconds at its start to rise from silence over, and at its end to
    /// fall to it: a transition's crossfade, or a fade from or to nothing.
    public var fadeIn: Double
    public var fadeOut: Double

    public init(url: URL, start: Double, sourceStart: Double, duration: Double, gain: Float = 1, speed: Double = 1,
                reversed: Bool = false, fadeIn: Double = 0, fadeOut: Double = 0) {
        self.url = url
        self.start = start
        self.sourceStart = sourceStart
        self.duration = duration
        self.gain = gain
        self.speed = speed
        self.reversed = reversed
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
    }

    /// The level at `seconds` into the source: equal-power fades, so a
    /// crossfade keeps the loudness even.
    func envelope(at seconds: Double) -> Float {
        var g = 1.0
        if fadeIn > 0, seconds < fadeIn { g = sin(max(seconds, 0) / fadeIn * .pi / 2) }
        if fadeOut > 0, duration - seconds < fadeOut { g = min(g, sin(max(duration - seconds, 0) / fadeOut * .pi / 2)) }
        return Float(g)
    }
}

/// A stretch of the finished mix: stereo, 48 kHz, kept under the ceiling by
/// Twine's limiter, with how loud it was.
public struct MixPiece: @unchecked Sendable {
    public let buffer: CMSampleBuffer
    /// Where it starts in the sequence, and how long it is, in seconds.
    public let time: Double
    public let duration: Double
    /// The loudest sample on each side, as heard (after the limiter), 0 to 1.
    public let peaks: (left: Float, right: Float)
    /// Whether the sum went over the ceiling before the limiter held it.
    public let over: Bool
}

/// The sequence's sound from a moment on, mixed a piece at a time: each
/// clip's file read only while it is heard, its level applied, the
/// sum sent through `PeakLimiter` (shared with Twine) so overlaps never
/// clip. Read it on one queue at a time.
public final class MixReader: @unchecked Sendable {
    public static let rate = 48000.0
    private let sources: [(source: SoundSource, first: Int64, end: Int64)]
    private var open: [Int: SourceReader] = [:]
    private var done = Set<Int>()
    private var limiter = PeakLimiter()
    /// The next frame to mix, and the next to hand over (the limiter holds
    /// a few back).
    private var position: Int64
    private var sent: Int64
    private let end: Int64
    /// Frames from the start of this reading to fade in over, so a jump into
    /// the middle of a sound does not click.
    private let fadeIn: Int64
    private let startFrame: Int64
    private let fadesOut: Bool
    private var finished = false
    private var cancelled = false

    /// The mix from `from` seconds on. Nil when there is nothing to hear.
    /// With `length`, only that much is read, faded out at its end: a
    /// snippet for scrubbing.
    public init?(_ sources: [SoundSource], from: Double, length: Double? = nil, fadeIn: Double = 0.004) {
        let placed = sources.compactMap { s -> (SoundSource, Int64, Int64)? in
            let first = Int64((s.start * Self.rate).rounded())
            let end = Int64(((s.start + s.duration) * Self.rate).rounded())
            return end > first && s.gain > 0 ? (s, first, end) : nil
        }
        let start = Int64((max(from, 0) * Self.rate).rounded())
        guard let last = placed.map(\.2).max(), last > start else { return nil }
        self.sources = placed.map { (source: $0.0, first: $0.1, end: $0.2) }
        position = start
        sent = start
        startFrame = start
        end = length.map { min(last, start + Int64($0 * Self.rate)) } ?? last
        fadesOut = length != nil
        self.fadeIn = Int64(fadeIn * Self.rate)
    }

    /// The next piece, about `frames` long; nil once everything is handed
    /// over.
    public func next(frames: Int = 2048) -> MixPiece? {
        while !finished, !cancelled {
            let count = Int(min(Int64(frames), end - position))
            var out: [Float]
            var over = false
            if count <= 0 {
                finished = true
                out = limiter.flush()
            } else {
                var mix = [Float](repeating: 0, count: count * 2)
                mixSources(into: &mix, count: count)
                applyFade(&mix, from: position)
                var peak: Float = 0
                for v in mix { peak = max(peak, abs(v)) }
                over = peak > limiter.ceiling
                position += Int64(count)
                out = limiter.process(mix)
            }
            guard !out.isEmpty, let buffer = Self.sample(out, at: sent) else { continue }
            var left: Float = 0, right: Float = 0
            for f in 0..<(out.count / 2) {
                left = max(left, abs(out[f * 2]))
                right = max(right, abs(out[f * 2 + 1]))
            }
            let piece = MixPiece(buffer: buffer, time: Double(sent) / Self.rate, duration: Double(out.count / 2) / Self.rate,
                                 peaks: (left, right), over: over)
            sent += Int64(out.count / 2)
            return piece
        }
        return nil
    }

    /// Stops reading; `next` hands over nothing more.
    public func cancel() {
        cancelled = true
        for reader in open.values { reader.cancel() }
        open = [:]
    }

    private func mixSources(into mix: inout [Float], count: Int) {
        let from = position, to = position + Int64(count)
        for (i, placed) in sources.enumerated() where !done.contains(i) {
            if placed.end <= from {
                open[i]?.cancel()
                open[i] = nil
                done.insert(i)
                continue
            }
            guard placed.first < to else { continue }
            let reader: SourceReader
            if let known = open[i] {
                reader = known
            } else {
                // Opened where the mix reaches it: from its start, or from
                // the middle when the reading begins inside it.
                let into = Double(max(from - placed.first, 0)) / Self.rate
                guard let made = SourceReader(placed.source, skipping: into) else {
                    done.insert(i)
                    continue
                }
                open[i] = made
                reader = made
            }
            let at = Int(max(placed.first - from, 0))
            let length = Int(min(placed.end, to) - (from + Int64(at)))
            guard length > 0 else { continue }
            let source = placed.source
            let into = from + Int64(at) - placed.first
            if source.fadeIn > 0 || source.fadeOut > 0 {
                reader.add(into: &mix, at: at, count: length) { k in
                    source.gain * source.envelope(at: Double(into + Int64(k)) / Self.rate)
                }
            } else {
                reader.add(into: &mix, at: at, count: length) { _ in source.gain }
            }
        }
    }

    private func applyFade(_ mix: inout [Float], from: Int64) {
        guard fadeIn > 0 else { return }
        for f in 0..<(mix.count / 2) {
            let at = from + Int64(f)
            var g: Float = 1
            if at - startFrame < fadeIn { g = Float(at - startFrame) / Float(fadeIn) }
            if fadesOut, end - at < fadeIn { g = min(g, Float(end - at) / Float(fadeIn)) }
            guard g < 1 else { continue }
            mix[f * 2] *= g
            mix[f * 2 + 1] *= g
        }
    }


    // MARK: Sample buffers

    static let format: CMAudioFormatDescription? = {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        return format
    }()

    static func sample(_ frames: [Float], at start: Int64) -> CMSampleBuffer? {
        guard let format, !frames.isEmpty else { return nil }
        let bytes = frames.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0,
                                                 blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = frames.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames.count / 2,
            presentationTimeStamp: CMTime(value: start, timescale: CMTimeScale(rate)), packetDescriptions: nil,
            sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    /// The interleaved floats in a buffer read with `FootageReader.settings`.
    static func floats(in sample: CMSampleBuffer) -> [Float] {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return [] }
        let length = CMBlockBufferGetDataLength(block)
        var out = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        out.withUnsafeMutableBytes { raw in
            _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        return out
    }
}

/// One clip's sound, read from a point on as 48 kHz stereo floats.
private final class SourceReader {
    private let footage: FootageReader
    private var stretch: Stretch?
    private var pending: [Float] = []
    private var index = 0
    private var exhausted = false

    /// Seconds of the clip a stretch is given before the first it is asked
    /// for, and after the last, so it is in full voice at both: a slowed clip
    /// cut in two sounds as it did in one.
    private static let around = 0.1

    init?(_ source: SoundSource, skipping into: Double) {
        guard source.speed != 1 || source.reversed else {
            guard let footage = FootageReader(source.url, from: source.sourceStart + into, length: source.duration - into) else { return nil }
            self.footage = footage
            return
        }
        // Backwards: all of it is read, then played from the end.
        let skipped = source.reversed ? 0 : into
        let around = source.speed == 1 ? 0 : Self.around
        let start = source.sourceStart + (skipped - around) * source.speed
        guard let footage = FootageReader(source.url, from: start, length: (source.duration - skipped + around * 2) * source.speed) else { return nil }
        self.footage = footage
        if source.speed != 1 {
            guard let stretch = Stretch(speed: source.speed, footage: { footage.fill($0, $1, $2) }) else { return nil }
            stretch.skip(Int((around * MixReader.rate).rounded()))
            self.stretch = stretch
        }
        guard source.reversed else { return }
        let frames = Int((source.duration * MixReader.rate).rounded())
        var all: [Float] = []
        all.reserveCapacity(frames * 2)
        while all.count < frames * 2, let more = read() { all += more }
        all += [Float](repeating: 0, count: max(frames * 2 - all.count, 0))
        var backwards = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            backwards[f * 2] = all[(frames - 1 - f) * 2]
            backwards[f * 2 + 1] = all[(frames - 1 - f) * 2 + 1]
        }
        pending = backwards
        index = min(Int(into * MixReader.rate) * 2, pending.count)
        exhausted = true
        stretch = nil
    }

    /// Adds `count` frames of this sound into `mix` from frame `at`, each at
    /// its `gain`. Past the file's end it adds nothing.
    func add(into mix: inout [Float], at: Int, count: Int, gain: (Int) -> Float) {
        var f = 0
        while f < count {
            if index >= pending.count {
                guard !exhausted, let more = read() else {
                    exhausted = true
                    return
                }
                pending = more
                index = 0
            }
            let available = (pending.count - index) / 2
            let take = min(available, count - f)
            for k in 0..<take {
                let g = gain(f + k)
                mix[(at + f + k) * 2] += pending[index + k * 2] * g
                mix[(at + f + k) * 2 + 1] += pending[index + k * 2 + 1] * g
            }
            index += take * 2
            f += take
        }
    }

    private func read() -> [Float]? {
        guard let stretch else { return footage.next() }
        let more = stretch.next()
        return more.isEmpty ? nil : more
    }

    func cancel() {
        exhausted = true
        footage.cancel()
    }
}

/// A stretch of a file's own sound, as 48 kHz stereo floats. What is asked
/// for before the file's start is silence, as is any gap in the track: in
/// some files the sound begins after the picture.
private final class FootageReader {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    /// The asset is held here: a track keeps only a weak hold on it.
    private let asset: AVAsset
    private var silence: Int
    /// Where in the file the next frame belongs, in frames.
    private var place: Int
    private var held: [Float]?
    private var pending: [Float] = []
    private var index = 0

    private static var settings: [String: Any] { [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
        AVSampleRateKey: MixReader.rate,
        AVNumberOfChannelsKey: 2,
    ] }

    init?(_ url: URL, from start: Double, length: Double) {
        let file = AVURLAsset(url: url)
        guard let track = Self.soundTrack(of: file), let reader = try? AVAssetReader(asset: file) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: Self.settings)
        output.alwaysCopiesSampleData = false
        let first = max(start, 0)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: first, preferredTimescale: 48000),
                                       duration: CMTime(seconds: max(start + length - first, 0), preferredTimescale: 48000))
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        asset = file
        self.reader = reader
        self.output = output
        silence = Int(((first - start) * MixReader.rate).rounded())
        place = Int((first * MixReader.rate).rounded())
    }

    /// The next frames as the file hands them over; nil at its end.
    func next() -> [Float]? {
        guard silence == 0 else {
            defer { silence = 0 }
            return [Float](repeating: 0, count: silence * 2)
        }
        if let held {
            self.held = nil
            return held
        }
        guard let sample = output.copyNextSampleBuffer() else { return nil }
        let frames = MixReader.floats(in: sample)
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let gap = time.isFinite ? Int((time * MixReader.rate).rounded()) - place : 0
        place += max(gap, 0) + frames.count / 2
        // A frame or two either way is only rounding.
        guard gap > 48 else { return frames }
        held = frames
        return [Float](repeating: 0, count: gap * 2)
    }

    /// Fills `count` frames, with silence past the end.
    func fill(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ count: Int) {
        var f = 0
        while f < count {
            if index >= pending.count {
                guard let more = next() else { break }
                pending = more
                index = 0
                continue
            }
            left[f] = pending[index]
            right[f] = pending[index + 1]
            index += 2
            f += 1
        }
        while f < count {
            left[f] = 0
            right[f] = 0
            f += 1
        }
    }

    func cancel() {
        if reader.status == .reading { reader.cancelReading() }
    }

    /// A file's first sound track. Loading tracks is asynchronous; the mix
    /// reads on its own queue, so it waits here, never on the main thread.
    private static func soundTrack(of file: AVURLAsset) -> AVAssetTrack? {
        let box = TrackBox()
        let wait = DispatchSemaphore(value: 0)
        let asset = AssetBox(asset: file)
        Task.detached {
            box.track = try? await asset.asset.loadTracks(withMediaType: .audio).first
            wait.signal()
        }
        wait.wait()
        return box.track
    }
}

private final class TrackBox: @unchecked Sendable {
    var track: AVAssetTrack?
}

private struct AssetBox: @unchecked Sendable {
    let asset: AVURLAsset
}
