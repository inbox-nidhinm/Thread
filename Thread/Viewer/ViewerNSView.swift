import AVFoundation
import AppKit
import CoreImage
import Metal
import QuartzCore
import ImageIO
import ThreadModel
import ThreadPlayback

/// The viewer's picture: the sequence at the playhead, drawn with Metal
/// from frames the `FrameCache` has decoded, so any moment shows at once
/// and scrubbing back is as smooth as forwards.
///
/// The video tracks are stacked bottom to top (V2 over V1), each clip
/// turned upright and fitted inside the frame, on black. An SDR sequence is
/// drawn in sRGB; an HLG or PQ one in extended linear BT.2020 with the
/// layer asking for high dynamic range, so on a screen that can, its
/// highlights go brighter than white, as the footage was shot.
///
/// While playing it keeps time with a display link: the sound's own time
/// when sound is playing (forwards at speed), its own clock otherwise
/// (faster, backwards, or a sequence with no sound). It moves the playhead
/// a frame at a time and reads the seconds ahead before they are needed.
@MainActor
final class ViewerNSView: NSView {
    private let editor: EditorModel
    /// Moves the playhead while playing. The export panel's preview shows
    /// the same playhead and leaves the clock to the main viewer.
    private let drivesClock: Bool
    private let metalLayer = CAMetalLayer()
    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()
    private lazy var context: CIContext? = device.map {
        CIContext(mtlDevice: $0, options: [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false, .name: "Thread viewer"])
    }
    private let cache = FrameCache.shared
    private var displayLink: CADisplayLink?
    /// Where playing started, in the sequence and in the Mac's time.
    private var startedAt: (time: Rational, host: CFTimeInterval)?
    /// Each file's upright turn, read once.
    private var turns: [URL: CGAffineTransform] = [:]
    private var readingTurns = Set<URL>()
    /// The moment last drawn whole; while a frame of a later one is still
    /// being read, the screen keeps it rather than going black.
    private var drawnTime: Rational?
    private var drawnRange: DynamicRange?
    private var hasDrawn = false

    init(editor: EditorModel, drivesClock: Bool = true) {
        self.editor = editor
        self.drivesClock = drivesClock
        super.init(frame: .zero)
        wantsLayer = true
        layer = metalLayer
        metalLayer.device = device
        metalLayer.framebufferOnly = false
        metalLayer.isOpaque = true
        metalLayer.backgroundColor = NSColor.black.cgColor
        Self.listenForFrames()
        NotificationCenter.default.addObserver(self, selector: #selector(framesArrived), name: Self.framesArrived, object: nil)
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    isolated deinit {
        displayLink?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Following the editor

    private func follow() {
        withObservationTracking {
            _ = editor.sequence
            _ = editor.project.media
            _ = editor.missing
            _ = editor.playhead
            _ = editor.isPlaying
            _ = editor.playRate
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.playingChanged()
                self.draw()
                self.follow()
            }
        }
    }

    private static let framesArrived = Notification.Name("ThreadFramesArrived")
    private static var listening = false
    private static func listenForFrames() {
        guard !listening else { return }
        listening = true
        FrameCache.shared.onArrival = { NotificationCenter.default.post(name: framesArrived, object: nil) }
    }

    @objc private func framesArrived() {
        if !editor.isPlaying { draw() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { draw(force: true) }
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        CATransaction.commit()
        draw(force: true)
    }

    // MARK: Playing

    private func playingChanged() {
        guard drivesClock else { return }
        if editor.isPlaying {
            if startedAt == nil || displayLink == nil {
                // From the start again when stopped at the end, or from the
                // end when going back from the start.
                if editor.playRate > 0, editor.playhead >= editor.sequenceEnd { editor.playhead = .zero }
                if editor.playRate < 0, editor.playhead <= .zero { editor.playhead = editor.sequenceEnd.floored(to: editor.rate) }
                startedAt = (editor.playhead, CACurrentMediaTime())
                startLink()
            }
        } else {
            startedAt = nil
            followingSound = false
            displayLink?.isPaused = true
        }
    }

    /// A new speed restarts the clock from where the playhead is.
    private var lastRate: Double = 1
    /// The picture is keeping the sound's time.
    private var followingSound = false
    private func startLink() {
        if displayLink == nil {
            displayLink = displayLink(target: self, selector: #selector(tick))
            displayLink?.add(to: .main, forMode: .common)
        }
        displayLink?.isPaused = false
        lastRate = editor.playRate
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard editor.isPlaying, var started = startedAt else { return }
        if editor.playRate != lastRate {
            started = (editor.playhead, CACurrentMediaTime())
            startedAt = started
            lastRate = editor.playRate
        }
        let end = editor.sequenceEnd
        var now: Rational
        if editor.playRate == 1, let sound = editor.player?.clock {
            now = sound
            followingSound = true
        } else if editor.playRate == 1, editor.player?.isStarting == true, !followingSound {
            // Sound on its way: hold the picture until it is heard.
            startedAt = (editor.playhead, CACurrentMediaTime())
            return
        } else {
            if followingSound {
                // The sound ran out (it is shorter than the picture): own
                // time from here, not from where playing began.
                followingSound = false
                started = (editor.playhead, CACurrentMediaTime())
                startedAt = started
            }
            let elapsed = (CACurrentMediaTime() - started.host) * editor.playRate
            now = started.time + Rational(seconds: elapsed, denominator: 60_000)
        }
        if now >= end || now <= .zero && editor.playRate < 0 {
            now = min(max(now, .zero), end)
            editor.isPlaying = false
            editor.playRate = 1
            editor.playhead = now.floored(to: editor.rate)
            return
        }
        let frame = now.floored(to: editor.rate)
        readAhead(from: now)
        if frame != editor.playhead {
            editor.playhead = frame
        }
    }

    /// Starts reading the next two seconds of every clip the playhead is
    /// heading into.
    private func readAhead(from time: Rational) {
        let sign = editor.playRate < 0 ? -1.0 : 1.0
        for step in [1.0, 2.0] {
            let t = time + Rational(seconds: sign * step * abs(editor.playRate) , denominator: 1000)
            for (clip, url, kind) in visibleClips(at: t) where kind == .video {
                cache.prefetch(url, at: (clip.sourceStart + (t - clip.start)).seconds)
            }
        }
    }

    // MARK: Drawing

    /// Each video track's clip at `time`, bottom track first, with its
    /// file; hidden tracks and missing files left out.
    private func visibleClips(at time: Rational) -> [(Clip, URL, MediaKind)] {
        var found: [(Clip, URL, MediaKind)] = []
        for track in editor.sequence.videoTracks where !track.isHidden {
            guard let clip = track.clips.first(where: { $0.start <= time && time < $0.end }),
                  !editor.missing.contains(clip.mediaID),
                  let asset = editor.asset(clip.mediaID), asset.kind != .audio,
                  let url = editor.url(of: asset) else { continue }
            found.append((clip, url, asset.kind))
        }
        return found
    }

    private func draw(force: Bool = false) {
        guard window != nil, let context, let queue else { return }
        let time = editor.playhead
        let format = editor.sequence.format
        let size = metalLayer.drawableSize
        guard size.width > 1, size.height > 1 else { return }
        if !force, drawnTime == time, drawnRange == format.dynamicRange { return }

        // The frame, in drawable pixels: the picture fills the view, which
        // has the sequence's shape.
        let frame = CGRect(origin: .zero, size: size)
        var picture = CIImage(color: .black).cropped(to: frame)
        var complete = true
        for (clip, url, kind) in visibleClips(at: time) {
            if kind == .image {
                guard let still = still(url) else {
                    complete = false
                    continue
                }
                picture = fitted(still, into: frame).composited(over: picture)
                continue
            }
            let seconds = (clip.sourceStart + (time - clip.start)).seconds
            guard let found = cache.frame(url, at: seconds) else {
                complete = false
                continue
            }
            // Keep the next second coming while scrubbing forwards.
            cache.prefetch(url, at: seconds + 1)
            picture = fitted(found.buffer, url: url, into: frame).composited(over: picture)
        }
        // A frame still being read: keep what is on screen, unless the
        // screen shows nothing yet.
        if !complete, hasDrawn, !force { return }

        let isHDR = format.dynamicRange.isHDR
        let space = CGColorSpace(name: isHDR ? CGColorSpace.extendedLinearITUR_2020 : CGColorSpace.sRGB)!
        if drawnRange != format.dynamicRange {
            metalLayer.pixelFormat = isHDR ? .rgba16Float : .bgra8Unorm
            metalLayer.colorspace = space
            metalLayer.preferredDynamicRange = isHDR ? .high : .standard
        }
        guard let drawable = metalLayer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: buffer)
        destination.colorSpace = space
        destination.isFlipped = true
        _ = try? context.startTask(toRender: picture, to: destination)
        buffer.present(drawable)
        buffer.commit()
        drawnTime = complete ? time : nil
        drawnRange = format.dynamicRange
        hasDrawn = true
    }

    /// A decoded frame turned upright as its file says, and fitted inside
    /// `frame`, centred, as Premiere Pro's Scale to Frame Size does.
    private func fitted(_ buffer: CVPixelBuffer, url: URL, into frame: CGRect) -> CIImage {
        var image = CIImage(cvPixelBuffer: buffer)
        if let turn = turn(of: url) {
            image = image.oriented(Self.orientation(turn))
        }
        return fitted(image, into: frame)
    }

    private func fitted(_ image: CIImage, into frame: CGRect) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let scale = min(frame.width / extent.width, frame.height / extent.height)
        return image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: frame.minX + (frame.width - extent.width * scale) / 2,
                                               y: frame.minY + (frame.height - extent.height * scale) / 2))
    }

    // MARK: Pictures

    /// Pictures on the timeline, read once each, upright, at most
    /// `stillSide` pixels on their long side, off the main thread.
    private var stills: [URL: CIImage] = [:]
    private var readingStills = Set<URL>()
    nonisolated private static let stillSide = 3840

    private func still(_ url: URL) -> CIImage? {
        if let known = stills[url] { return known }
        guard !readingStills.contains(url) else { return nil }
        readingStills.insert(url)
        Task.detached(priority: .userInitiated) {
            let image = Self.readStill(url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.readingStills.remove(url)
                if let image { self.stills[url] = CIImage(cgImage: image) }
                self.draw(force: true)
            }
        }
        return nil
    }

    nonisolated private static func readStill(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: stillSide,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The file's turn, or nil while it is read (drawn as stored meanwhile).
    private func turn(of url: URL) -> CGAffineTransform? {
        if let known = turns[url] { return known }
        guard !readingTurns.contains(url) else { return nil }
        readingTurns.insert(url)
        Task { [weak self] in
            let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first
            let turn = (try? await track?.load(.preferredTransform)) ?? .identity
            guard let self else { return }
            self.turns[url] = turn
            self.draw(force: true)
        }
        return nil
    }

    /// A phone's portrait video is stored on its side with a quarter turn
    /// to show it upright.
    private static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (t.a.rounded(), t.b.rounded(), t.c.rounded(), t.d.rounded()) {
        case (0, 1, -1, 0): .right
        case (-1, 0, 0, -1): .down
        case (0, -1, 1, 0): .left
        default: .up
        }
    }

    func close() {
        displayLink?.invalidate()
        displayLink = nil
    }
}
