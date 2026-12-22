import CoreGraphics
import CoreVideo
import Foundation

/// Twine projects' pictures, drawn in the background and kept in memory for
/// the viewer, as `FrameCache` keeps footage. Asking for one not drawn yet
/// returns nil and starts drawing it.
///
/// Each project draws on a thread of its own. What it is asked for replaces
/// what it was asked for before, so a fast scrub never leaves a queue behind
/// it. While playing, the moments coming up are drawn ahead; a project too
/// heavy to keep up shows its latest picture a little late rather than
/// holding the whole viewer still.
public final class TwineFrames: @unchecked Sendable {
    public static let shared = TwineFrames()

    /// Called on the main thread when a picture asked for is drawn, or a
    /// project turns out not to be readable.
    public var onArrival: (@MainActor @Sendable () -> Void)?

    public enum Found: @unchecked Sendable {
        case picture(CVPixelBuffer)
        /// Another size of it, or while playing one a little late: shown
        /// until the one asked for is drawn.
        case rough(CVPixelBuffer)
        /// Being drawn.
        case coming
        /// The project cannot be read: nothing to wait for.
        case none
    }

    /// A picture this late still stands in for one being drawn, while
    /// playing, in seconds.
    private static let late = 0.25

    private static let step: CGFloat = 320

    private struct Key: Hashable {
        /// In 60,000ths of a second: finer than any frame rate.
        let tick: Int64
        let width: Int
        let height: Int
        var seconds: Double { Double(tick) / 60_000 }
        init(_ seconds: Double, _ width: Int, _ height: Int) {
            (tick, self.width, self.height) = (Int64((seconds * 60_000).rounded()), width, height)
        }
    }

    /// Everything in it is read and written inside `lock`.
    private final class Source: @unchecked Sendable {
        let url: URL
        let queue: DispatchQueue
        var painter: TwinePainter?
        var size: CGSize?
        var failed = false
        var isDrawing = false
        /// The one being drawn, which is neither wanted again nor kept yet.
        var drawing: Key?
        var wanted: [Key] = []
        var kept: [Key: (buffer: CVPixelBuffer, used: UInt64)] = [:]

        init(_ url: URL) {
            self.url = url
            queue = DispatchQueue(label: "Thread Twine frames", qos: .userInitiated)
        }
    }

    /// The memory kept pictures may take, in bytes.
    private let budget: Int
    private let lock = NSLock()
    private var sources: [URL: Source] = [:]
    private var bytes = 0
    private var clock: UInt64 = 0

    public init(budget: Int? = nil) {
        let memory = Int(clamping: ProcessInfo.processInfo.physicalMemory)
        self.budget = budget ?? min(max(memory / 16, 512 << 20), 1 << 30)
    }

    /// The picture of `url` at `seconds`, for a clip fitted in `frame` at
    /// `scale`. `ahead` are the moments the playhead comes to next, soonest
    /// first; empty when it stands still.
    public func frame(_ url: URL, at seconds: Double, ahead: [Double] = [], fitting frame: CGSize, scale: Double,
                      atMost most: CGFloat) -> Found {
        lock.lock()
        defer { lock.unlock() }
        let source = source(url)
        guard !source.failed else { return .none }
        guard let size = source.size else {
            open(source)
            return .coming
        }
        let (width, height) = TwinePainter.pixels(of: size, fitting: frame, scale: scale, atMost: most, step: Self.step)
        let key = Key(seconds, width, height)
        clock += 1
        source.wanted = ([key] + ahead.map { Key($0, width, height) }).filter { source.kept[$0] == nil && source.drawing != $0 }
        // Pictures about to show count as used, so none is let go before it is.
        for time in ahead { source.kept[Key(time, width, height)]?.used = clock }
        if !source.isDrawing, !source.wanted.isEmpty { draw(source) }
        if let found = source.kept[key] {
            source.kept[key]?.used = clock
            return .picture(found.buffer)
        }
        if let other = source.kept.first(where: { $0.key.tick == key.tick }) { return .rough(other.value.buffer) }
        guard let next = ahead.first else { return .coming }
        // Playing and not ready: the nearest one just behind the playhead.
        let way: Double = next < seconds ? -1 : 1
        let behind = source.kept.filter { (0...Self.late).contains((seconds - $0.key.seconds) * way) }
        return behind.min { ($1.key.seconds - $0.key.seconds) * way < 0 }.map { .rough($0.value.buffer) } ?? .coming
    }

    /// Has a clip about to show opened, which takes the longest, and its
    /// first moments drawn.
    public func prefetch(_ url: URL, at moments: [Double], fitting frame: CGSize, scale: Double, atMost most: CGFloat) {
        lock.lock()
        defer { lock.unlock() }
        let source = source(url)
        guard !source.failed else { return }
        guard let size = source.size else { return open(source) }
        let (width, height) = TwinePainter.pixels(of: size, fitting: frame, scale: scale, atMost: most, step: Self.step)
        for key in moments.map({ Key($0, width, height) }) where source.kept[key] == nil && source.drawing != key && !source.wanted.contains(key) {
            source.wanted.append(key)
        }
        if !source.isDrawing, !source.wanted.isEmpty { draw(source) }
    }

    /// Lets go of every project but these.
    public func keep(only urls: Set<URL>) {
        lock.lock()
        defer { lock.unlock() }
        for (url, source) in sources where !urls.contains(url) { forget(source) }
    }

    /// This project was saved again: once read, `twine` takes the place of
    /// the one being drawn, whose pictures go. Until then they show, so the
    /// viewer is never left without one.
    public func replace(_ url: URL, with twine: TwineProject) {
        lock.lock()
        defer { lock.unlock() }
        guard let old = sources[url] else { return }
        forget(old)
        let source = source(url)
        source.painter = TwinePainter(twine)
        source.size = source.painter?.size
    }

    /// What is kept as counted, and as it is: the same, or pictures are let
    /// go as soon as they are drawn. For tests.
    var counted: (bytes: Int, kept: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (bytes, sources.values.reduce(0) { $0 + $1.kept.values.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) } })
    }

    // MARK: Inside the lock

    private func source(_ url: URL) -> Source {
        if let known = sources[url] { return known }
        let made = Source(url)
        sources[url] = made
        return made
    }

    private func forget(_ source: Source) {
        bytes -= source.kept.values.reduce(0) { $0 + CVPixelBufferGetDataSize($1.buffer) }
        source.kept = [:]
        source.wanted = []
        sources[source.url] = nil
    }

    private func open(_ source: Source) {
        guard !source.isDrawing else { return }
        source.isDrawing = true
        source.queue.async { [self] in
            let painter = (try? TwineProject(source.url)).map(TwinePainter.init)
            lock.lock()
            source.isDrawing = false
            source.painter = painter
            source.size = painter?.size
            source.failed = painter == nil
            lock.unlock()
            arrived()
        }
    }

    private func draw(_ source: Source) {
        guard let painter = source.painter, let key = source.wanted.first else { return }
        source.wanted.removeFirst()
        source.isDrawing = true
        source.drawing = key
        source.queue.async { [self] in
            let buffer = painter.frame(at: key.seconds, width: key.width, height: key.height, quality: .preview)
            lock.lock()
            source.isDrawing = false
            source.drawing = nil
            // Let go of meanwhile: its picture is no longer anyone's.
            guard sources[source.url] === source else { return lock.unlock() }
            if let buffer {
                clock += 1
                if let was = source.kept[key] { bytes -= CVPixelBufferGetDataSize(was.buffer) }
                source.kept[key] = (buffer, clock)
                bytes += CVPixelBufferGetDataSize(buffer)
                trim()
            } else {
                source.failed = true
            }
            if !source.wanted.isEmpty { draw(source) }
            lock.unlock()
            arrived()
        }
    }

    private func trim() {
        while bytes > budget {
            let oldest = sources.values.compactMap { source in
                source.kept.min { $0.value.used < $1.value.used }.map { (source, $0.key, $0.value) }
            }.min { $0.2.used < $1.2.used }
            guard let (source, key, entry) = oldest else { return }
            source.kept[key] = nil
            bytes -= CVPixelBufferGetDataSize(entry.buffer)
        }
    }

    private func arrived() {
        DispatchQueue.main.async { [self] in MainActor.assumeIsolated { onArrival?() } }
    }
}
