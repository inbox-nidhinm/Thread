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
/// read yet returns nil and starts reading its second; `onArrival` is called
/// on the main thread as soon as that frame is decoded, and again when the
/// second is whole.
///
/// A frame asked for comes before any reading ahead. After a jump its second
/// is read from that very frame, and the part before it afterwards; what is
/// still being read for the place left behind is stopped, since the Mac's
/// decoder is shared. While the playhead keeps moving (a scrub, playing)
/// nothing is stopped and seconds are read whole: a reading cannot stop until
/// its first frame is out, so stopping many piles them up.
///
/// Frames are scaled down to at most `maxWidth` pixels wide as they are
/// decoded (the viewer never shows more), and keep the file's colour tags,
/// so HDR stays HDR: 10-bit video is decoded to 10 bits.
public final class FrameCache: @unchecked Sendable {
    public static let shared = FrameCache()

    /// The widest a kept frame is, in pixels.
    public static let maxWidth = 1920
    /// How many seconds are read at once, and how many after a jump, when
    /// one more may be stopping. All that run count, wanted or not.
    public static let readersAtOnce = 2
    static let readersAfterJump = 3
    /// How many asked-for seconds wait to be read; older asks are dropped
    /// when scrubbing moves on.
    public static let waitingAtMost = 6
    /// Not asked for again in this long, in seconds, a second is no longer
    /// where the playhead is.
    private static let stale = 0.05
    /// The playhead still for this long before it moves: a jump, not a scrub.
    private static let still = 0.1
    /// Asks this close together are one picture's, for several layers.
    private static let together = 0.012

    /// How far before the frame wanted a reading starts, so the frame showing
    /// then is in it, and how far into its second is worth starting at it.
    private static let runUp = 0.05
    private static let worthSkipping = 0.1

    /// The memory kept frames may take, in bytes: an eighth of the Mac's
    /// memory, between 512 MB and 2 GB.
    public var budget: Int

    /// Called on the main thread when a frame asked for, or a whole second,
    /// has been read.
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

    /// The frames of one second, in time order: all of them, or while it is
    /// being read those that are in.
    private final class Segment {
        var frames: [Frame] = []
        var bytes = 0
        var lastUse: UInt64 = 0
        var isWhole = false
        /// Up to where the last frame shows, when its length is known.
        var end: Double?
        /// Read from a frame part way in: what comes before this is not in
        /// `frames` but read afterwards, into `head`.
        var headEnd: Double?
        var head: [Frame] = []
        var headShown: Double?

        /// Whether the frame showing at `seconds` is surely among them.
        func covers(_ seconds: Double) -> Bool {
            if isWhole { return true }
            if let first = frames.first, let last = frames.last, headEnd == nil || seconds >= first.time,
               seconds < max(last.time, end ?? last.time) { return true }
            guard let last = head.last else { return false }
            return seconds < max(last.time, headShown ?? last.time)
        }

        /// The newest frame no later than `seconds`.
        func frame(at seconds: Double) -> Frame? {
            frames.last { $0.time <= seconds } ?? head.last { $0.time <= seconds }
        }
    }

    /// A second being read, or waiting to be.
    private final class Ask {
        let key: Key
        /// The moment waited for; nil when only read ahead, or once in.
        var wanted: Double?
        var at: Double
        /// All of the second, from a frame part way in, or what is before
        /// one read so.
        var part = Part.whole
        enum Part { case whole, tail, head }
        init(_ key: Key, wanted: Double?, at: Double) {
            self.key = key
            self.wanted = wanted
            self.at = at
        }
    }

    private let lock = NSLock()
    private var segments: [Key: Segment] = [:]
    private var bytes = 0
    private var clock: UInt64 = 0
    /// Seconds being read now, and seconds waiting (newest last). A reading
    /// taken out of here stops at its next frame and keeps nothing.
    private var reading: [Key: Ask] = [:]
    private var waiting: [Ask] = []
    /// Readings going on, those told to stop included.
    private var running = 0
    /// The moment last asked for in each file, when one last changed, and
    /// whether that came after a stillness.
    private var lastAsked: [URL: Double] = [:]
    private var lastMove = -Double.infinity
    private var isJump = true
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
        noteMoveLocked(url, to: seconds)
        guard let segment = segments[key], segment.covers(seconds) else {
            askLocked(key, wanted: seconds)
            return nil
        }
        clock += 1
        segment.lastUse = clock
        // A hair of slack, so a time a rounding below a frame's start still
        // finds it.
        let slack = 1e-4
        if let found = segment.frame(at: seconds + slack) { return found }
        // Before this second's first frame: the frame carried over from the
        // second before, when it is kept.
        if let previous = segments[Key(url: url, second: second - 1)]?.frames.last { return previous }
        return segment.head.first ?? segment.frames.first
    }

    private func noteMoveLocked(_ url: URL, to seconds: Double) {
        guard lastAsked.updateValue(seconds, forKey: url) != seconds else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastMove > Self.together { isJump = now - lastMove >= Self.still }
        lastMove = now
    }

    /// Whether the second holding `seconds` is kept.
    public func has(_ url: URL, at seconds: Double) -> Bool {
        let key = Key(url: url, second: Int(seconds.rounded(.down)))
        lock.lock()
        defer { lock.unlock() }
        return segments[key]?.isWhole == true || empty.contains(key)
    }

    /// Starts reading the second holding `seconds`, if it is not kept: for
    /// reading ahead of the playhead.
    public func prefetch(_ url: URL, at seconds: Double) {
        guard seconds >= 0 else { return }
        let key = Key(url: url, second: Int(seconds.rounded(.down)))
        lock.lock()
        defer { lock.unlock() }
        guard segments[key]?.isWhole != true else { return }
        askLocked(key, wanted: nil)
    }

    /// Forgets every frame of a file (it changed on disk), or of all.
    public func forget(_ url: URL? = nil) {
        lock.lock()
        defer { lock.unlock() }
        dropLocked { url == nil || $0 == url }
        empty = empty.filter { url != nil && $0.url != url }
    }

    /// Lets go of every frame of files not in `files`: projects closed or
    /// out of sight.
    public func keep(only files: Set<URL>) {
        lock.lock()
        defer { lock.unlock() }
        dropLocked { !files.contains($0) }
    }

    private func dropLocked(_ gone: (URL) -> Bool) {
        for key in reading.keys where gone(key.url) { reading[key] = nil }
        waiting.removeAll { gone($0.key.url) }
        lastAsked = lastAsked.filter { !gone($0.key) }
        for key in segments.keys where gone(key.url) { removeLocked(key) }
    }

    private func removeLocked(_ key: Key) {
        bytes -= segments.removeValue(forKey: key)?.bytes ?? 0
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

    private func askLocked(_ key: Key, wanted: Double?) {
        guard key.second >= 0, !empty.contains(key) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let known = reading[key] {
            known.at = now
            if let wanted { known.wanted = wanted }
        } else {
            let earlier = waiting.first { $0.key == key }
            waiting.removeAll { $0.key == key }
            waiting.append(Ask(key, wanted: wanted ?? earlier?.wanted, at: now))
            if wanted != nil { makeWayLocked(now) }
            if waiting.count > Self.waitingAtMost { waiting.removeFirst(waiting.count - Self.waitingAtMost) }
        }
        startLocked()
    }

    /// A frame is waited for somewhere new: after a jump, what is read for
    /// the place left behind stops, and what was read of it goes.
    private func makeWayLocked(_ now: Double) {
        for ask in waiting where now - ask.at > Self.stale { ask.wanted = nil }
        guard isJump else { return }
        for ask in Array(reading.values) where now - ask.at > Self.stale {
            reading[ask.key] = nil
            removeLocked(ask.key)
        }
    }

    /// Frames waited for first, the newest ask first; reading ahead only
    /// once none is waited for.
    private func startLocked() {
        while let next = waiting.lastIndex(where: { $0.wanted != nil }) ?? waiting.indices.last {
            let ask = waiting[next]
            let room = ask.wanted != nil ? running < (isJump ? Self.readersAfterJump : Self.readersAtOnce)
                : running < Self.readersAtOnce && !reading.values.contains { $0.wanted != nil }
            guard room else { return }
            waiting.remove(at: next)
            reading[ask.key] = ask
            running += 1
            let top = Double(ask.key.second)
            var from = top, to = top + 1
            if let headEnd = segments[ask.key]?.headEnd {
                to = headEnd
                ask.part = .head
            } else if isJump, let wanted = ask.wanted, wanted - top > Self.worthSkipping {
                from = wanted - Self.runUp
                ask.part = .tail
            }
            Task.detached(priority: .userInitiated) { [self, from, to] in
                let frames = await Self.read(ask.key.url, second: ask.key.second, from: from, to: to) { add($0, end: $1, to: ask) }
                finish(ask, from: from, failed: frames == nil)
            }
        }
    }

    /// A frame decoded. False when it is no longer wanted.
    private func add(_ frame: Frame, end: Double?, to ask: Ask) -> Bool {
        lock.lock()
        guard reading[ask.key] === ask else {
            lock.unlock()
            return false
        }
        let segment = segments[ask.key] ?? Segment()
        if segments[ask.key] == nil {
            clock += 1
            segment.lastUse = clock
            segments[ask.key] = segment
        }
        if ask.part == .head {
            if Self.insert(frame, into: &segment.head) { segment.headShown = end }
        } else {
            if Self.insert(frame, into: &segment.frames) { segment.end = end }
            if ask.part == .tail { segment.headEnd = segment.frames[0].time }
        }
        let size = CVPixelBufferGetDataSize(frame.buffer)
        segment.bytes += size
        bytes += size
        evictLocked(to: budget, keeping: ask.key)
        // The one waited for is in: shown at once, the rest read after it.
        var isIn = false
        if let wanted = ask.wanted, segment.covers(wanted) {
            isIn = true
            ask.wanted = nil
            startLocked()
        }
        lock.unlock()
        if isIn { arrived() }
        return true
    }

    /// Puts a frame in its place, in case they do not come in order. True
    /// when it is the last.
    private static func insert(_ frame: Frame, into frames: inout [Frame]) -> Bool {
        let place = frames.lastIndex { $0.time <= frame.time }.map { $0 + 1 } ?? 0
        frames.insert(frame, at: place)
        return place == frames.count - 1
    }

    private func finish(_ ask: Ask, from: Double, failed: Bool) {
        lock.lock()
        running -= 1
        if reading[ask.key] === ask {
            reading[ask.key] = nil
            let segment = segments[ask.key]
            if failed, segment?.frames.isEmpty != false {
                removeLocked(ask.key)
                empty.insert(ask.key)
            } else if ask.part == .tail {
                // The part before it next, ahead of more reading ahead, as
                // playing backwards from here needs it at once. The
                // first frame is stamped with where the reading started, not
                // its own time, so it is read again with that part.
                let part = segment ?? Segment()
                segments[ask.key] = part
                part.headEnd = part.frames.isEmpty ? from : part.frames.count > 1 ? part.frames[1].time : Double(ask.key.second + 1)
                if !part.frames.isEmpty { part.end = .infinity }
                let wanted = ask.wanted.flatMap { part.covers($0) ? nil : $0 }
                waiting.append(Ask(ask.key, wanted: wanted, at: ask.at))
            } else if let segment, !(segment.frames.isEmpty && segment.head.isEmpty) {
                if ask.part == .head, !segment.head.isEmpty, let first = segment.frames.first {
                    let size = CVPixelBufferGetDataSize(first.buffer)
                    segment.bytes -= size
                    bytes -= size
                    segment.frames.removeFirst()
                }
                segment.frames = segment.head + segment.frames
                segment.head = []
                segment.headEnd = nil
                segment.isWhole = true
            } else {
                removeLocked(ask.key)
                empty.insert(ask.key)
            }
        }
        startLocked()
        lock.unlock()
        arrived()
    }

    private func arrived() {
        if let onArrival { Task { @MainActor in onArrival() } }
    }

    private func evictLocked(to size: Int, keeping kept: Key? = nil) {
        guard bytes > size else { return }
        let order = segments.filter { $0.key != kept && reading[$0.key] == nil }.sorted { $0.value.lastUse < $1.value.lastUse }
        for (key, _) in order {
            guard bytes > size else { break }
            removeLocked(key)
            waiting.removeAll { $0.key == key && $0.wanted == nil }
        }
    }

    /// Every frame of one second of a file's video, or of the part of it
    /// between `from` and `to` (with the frame showing at `from`), scaled to at most
    /// `maxWidth` wide, kept at 10 bits when the file has them. Nil when the
    /// file cannot be read; empty past its end. Each is handed to `each` as
    /// it is decoded, with where it stops showing if the file says; reading
    /// stops when that returns false.
    static func read(_ url: URL, second: Int, from: Double? = nil, to: Double? = nil,
                     each: (Frame, Double?) -> Bool = { _, _ in true }) async -> [Frame]? {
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
        let last = to ?? Double(second + 1)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from ?? Double(second), preferredTimescale: 90000),
                                       end: CMTime(seconds: last, preferredTimescale: 90000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var frames: [Frame] = []
        var goesOn = true
        while goesOn {
            goesOn = autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return true }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                // The reader may hand back a frame or two from before the
                // second it was asked for; those belong to the second before.
                guard time.isFinite, time >= Double(second) - 1e-6, time < last - 1e-6 else { return true }
                let frame = Frame(time: time, buffer: buffer)
                frames.append(frame)
                let length = CMSampleBufferGetDuration(sample)
                guard each(frame, length.isNumeric && length.seconds > 0 ? time + length.seconds : nil) else {
                    reader.cancelReading()
                    return false
                }
                return true
            }
        }
        if reader.status == .failed { return nil }
        return frames.sorted { $0.time < $1.time }
    }
}
