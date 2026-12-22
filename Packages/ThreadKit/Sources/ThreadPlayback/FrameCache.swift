import AVFoundation
import CoreVideo
import Foundation

/// Decoded video frames, kept in memory so the viewer can show any moment
/// at once, backwards as smoothly as forwards.
///
/// Video files are packed for playing forwards: a frame can only be decoded
/// from the key frame before it. So frames are read a second at a time (a
/// segment: every frame whose time falls in that whole second of the file),
/// in the background, and kept until the memory they take passes `budget`,
/// the least recently shown going first. Asking for a frame that is not
/// read yet returns the nearest kept one, or nil, and starts reading its
/// second; `onArrival` is called on the main thread as each second comes in.
///
/// Frames are scaled down to at most `maxWidth` pixels wide as they are
/// decoded (the viewer never shows more), and keep the file's colour tags,
/// so HDR stays HDR: 10-bit video is decoded to 10 bits.
public final class FrameCache: @unchecked Sendable {
    public static let shared = FrameCache()

    /// The widest a kept frame is, in pixels.
    public static let maxWidth = 1920
    /// How many seconds are read at once.
    public static let readersAtOnce = 2
    /// How many asked-for seconds wait to be read; older asks are dropped
    /// when scrubbing moves on.
    public static let waitingAtMost = 6

    /// The memory kept frames may take, in bytes: an eighth of the Mac's
    /// memory, between 512 MB and 2 GB.
    public var budget: Int

    /// Called on the main thread when a second of frames has been read.
    public var onArrival: (@MainActor @Sendable () -> Void)?

    public struct Frame: @unchecked Sendable {
        /// Seconds into the file.
        public let time: Double
        public let buffer: CVPixelBuffer
    }

    private struct Key: Hashable {
        let url: URL
        let second: Int
    }

    private final class Segment {
        let frames: [Frame]
        let bytes: Int
        var lastUse: UInt64
        init(frames: [Frame], bytes: Int, lastUse: UInt64) {
            self.frames = frames
            self.bytes = bytes
            self.lastUse = lastUse
        }
    }

    private let lock = NSLock()
    private var segments: [Key: Segment] = [:]
    private var bytes = 0
    private var clock: UInt64 = 0
    /// Seconds being read now, and seconds waiting (newest last).
    private var reading = Set<Key>()
    private var waiting: [Key] = []
    /// Seconds being read that were let go of meanwhile: dropped as they
    /// come in.
    private var unwanted = Set<Key>()
    /// Seconds a file does not have (past its end, or unreadable).
    private var empty = Set<Key>()

    public init(budget: Int? = nil) {
        let memory = Int(clamping: ProcessInfo.processInfo.physicalMemory)
        self.budget = budget ?? min(max(memory / 8, 512 << 20), 2 << 30)
    }

    // MARK: Asking

    /// The frame showing at `seconds` into the file: the last one starting
    /// at or before it. Nil when that second is not read yet, which starts
    /// reading it.
    public func frame(_ url: URL, at seconds: Double) -> Frame? {
        let second = Int(seconds.rounded(.down))
        let key = Key(url: url, second: second)
        lock.lock()
        defer { lock.unlock() }
        guard let segment = segments[key] else {
            askLocked(key)
            return nil
        }
        clock += 1
        segment.lastUse = clock
        // A hair of slack, so a time a rounding below a frame's start still
        // finds it.
        let slack = 1e-4
        if let found = segment.frames.last(where: { $0.time <= seconds + slack }) { return found }
        // Before this second's first frame: the frame carried over from the
        // second before, when it is kept.
        if let previous = segments[Key(url: url, second: second - 1)]?.frames.last { return previous }
        return segment.frames.first
    }

    /// Whether the second holding `seconds` is kept.
    public func has(_ url: URL, at seconds: Double) -> Bool {
        let key = Key(url: url, second: Int(seconds.rounded(.down)))
        lock.lock()
        defer { lock.unlock() }
        return segments[key] != nil || empty.contains(key)
    }

    /// Starts reading the second holding `seconds`, if it is not kept: for
    /// reading ahead of the playhead.
    public func prefetch(_ url: URL, at seconds: Double) {
        guard seconds >= 0 else { return }
        let key = Key(url: url, second: Int(seconds.rounded(.down)))
        lock.lock()
        defer { lock.unlock() }
        guard segments[key] == nil else { return }
        askLocked(key)
    }

    /// Forgets every frame of a file (it changed on disk), or of all.
    public func forget(_ url: URL? = nil) {
        lock.lock()
        defer { lock.unlock() }
        for key in segments.keys where url == nil || key.url == url {
            bytes -= segments[key]?.bytes ?? 0
            segments[key] = nil
        }
        empty = empty.filter { url != nil && $0.url != url }
        waiting.removeAll { url == nil || $0.url == url }
        unwanted.formUnion(reading.filter { url == nil || $0.url == url })
    }

    /// Lets go of every frame of files not in `files`: projects closed or
    /// out of sight.
    public func keep(only files: Set<URL>) {
        lock.lock()
        defer { lock.unlock() }
        for key in segments.keys where !files.contains(key.url) {
            bytes -= segments[key]?.bytes ?? 0
            segments[key] = nil
        }
        waiting.removeAll { !files.contains($0.url) }
        unwanted.formUnion(reading.filter { !files.contains($0.url) })
    }

    /// Lets go of the least recently shown until at most `size` bytes are
    /// kept: the Mac is short of memory.
    public func trim(to size: Int) {
        lock.lock()
        defer { lock.unlock() }
        evictLocked(to: size)
    }

    /// The memory kept frames take now, in bytes.
    public var bytesKept: Int {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }

    // MARK: Reading

    private func askLocked(_ key: Key) {
        guard key.second >= 0, !empty.contains(key) else { return }
        guard !reading.contains(key) else {
            unwanted.remove(key)
            return
        }
        waiting.removeAll { $0 == key }
        waiting.append(key)
        if waiting.count > Self.waitingAtMost { waiting.removeFirst(waiting.count - Self.waitingAtMost) }
        startLocked()
    }

    private func startLocked() {
        while reading.count < Self.readersAtOnce, let key = waiting.popLast() {
            reading.insert(key)
            Task.detached(priority: .userInitiated) { [self] in
                let frames = await Self.read(key.url, second: key.second)
                finish(key, frames)
            }
        }
    }

    private func finish(_ key: Key, _ frames: [Frame]?) {
        lock.lock()
        reading.remove(key)
        if unwanted.remove(key) != nil {
            // Let go of while it was read.
        } else if let frames, !frames.isEmpty {
            let size = frames.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) }
            clock += 1
            segments[key] = Segment(frames: frames, bytes: size, lastUse: clock)
            bytes += size
            evictLocked(to: budget, keeping: key)
        } else {
            empty.insert(key)
        }
        startLocked()
        lock.unlock()
        if let onArrival {
            Task { @MainActor in onArrival() }
        }
    }

    private func evictLocked(to size: Int, keeping kept: Key? = nil) {
        guard bytes > size else { return }
        let order = segments.filter { $0.key != kept }.sorted { $0.value.lastUse < $1.value.lastUse }
        for (key, segment) in order {
            guard bytes > size else { break }
            segments[key] = nil
            bytes -= segment.bytes
        }
    }

    /// Every frame of one second of a file's video, scaled to at most
    /// `maxWidth` wide, kept at 10 bits when the file has them. Nil when the
    /// file cannot be read; empty past its end.
    static func read(_ url: URL, second: Int) async -> [Frame]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, descriptions) = try? await track.load(.naturalSize, .formatDescriptions) else { return nil }
        let deep = descriptions.contains { description in
            let bits = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int
            let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            return (bits ?? 8) > 8
                || transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
                || transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
        }
        let scale = min(1, Double(maxWidth) / Double(max(size.width, 1)))
        // Even sizes, as the decoder wants for 4:2:0.
        let width = Int((Double(size.width) * scale / 2).rounded()) * 2
        let height = Int((Double(size.height) * scale / 2).rounded()) * 2
        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: deep
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let start = CMTime(value: CMTimeValue(second), timescale: 1)
        reader.timeRange = CMTimeRange(start: start, duration: CMTime(value: 1, timescale: 1))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var frames: [Frame] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            // The reader may hand back a frame or two from before the second
            // it was asked for; those belong to the second before.
            guard time.isFinite, time >= Double(second) - 1e-6, time < Double(second + 1) - 1e-6 else { continue }
            frames.append(Frame(time: time, buffer: buffer))
        }
        if reader.status == .failed { return nil }
        return frames.sorted { $0.time < $1.time }
    }
}
