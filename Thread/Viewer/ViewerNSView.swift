import AVFoundation
import AppKit
import CoreImage
import Metal
import QuartzCore
import ThreadModel
import ThreadPlayback
import ThreadTwine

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
    private var drawnProxies = 0
    private var drawnTwines = 0
    private var drawnFootage: [UUID: Set<UUID>] = [:]
    /// The picture on screen has a Twine clip in it that is still being
    /// drawn as asked for.
    private var drawnRough = false
    private var drawnSequence: EditSequence?
    private var drawnMedia: [MediaAsset]?
    private var drawnMissing: Set<UUID>?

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

    /// What is drawn: the sequence at the playhead, or as a drag on the
    /// timeline would leave it, or at the Blade's line. The export panel's
    /// preview keeps to the playhead.
    private var shownSequence: EditSequence { drivesClock ? editor.viewedSequence : editor.sequence }
    private var shownTime: Rational {
        if holdsLastFrame { return editor.playheadFrame }
        return drivesClock ? editor.viewedTime : editor.playhead
    }
    /// At the end, the last frame rather than the black after it: on the
    /// whole screen, where a video stops on its last picture.
    var holdsLastFrame = false

    private func follow() {
        withObservationTracking {
            _ = shownSequence
            _ = shownTime
            _ = editor.project.media
            _ = editor.missing
            _ = editor.playhead
            _ = editor.isPlaying
            _ = editor.playRate
            _ = ProxyLibrary.shared.version
            _ = editor.twineVersion
            _ = editor.footage
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // Another file to read (a proxy made, or the switch): the same
                // moment is drawn again from it.
                if self.drawnProxies != ProxyLibrary.shared.version { self.drawnTime = nil }
                // A Twine project saved again.
                if self.drawnTwines != self.editor.twineVersion || self.drawnFootage != self.editor.footage { self.drawnTime = nil }
                // A picture that could not be read may be there again.
                if self.drawnMissing != self.editor.missing { self.forgetStills() }
                // So is an edit, or a file lost or found, at the playhead.
                if self.drawnSequence != self.shownSequence || self.drawnMedia != self.editor.project.media
                    || self.drawnMissing != self.editor.missing { self.drawnTime = nil }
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
        TwineFrames.shared.onArrival = { NotificationCenter.default.post(name: framesArrived, object: nil) }
    }

    @objc private func framesArrived() {
        if !editor.isPlaying { draw(force: drawnRough) }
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
        var frame = now.floored(to: editor.rate)
        if let slower = editor.playbackRate {
            // Fewer pictures a second, the speed as it was, and never behind
            // where playing began.
            frame = now.floored(to: slower).floored(to: editor.rate)
            if editor.playRate > 0 { frame = max(frame, started.time.floored(to: editor.rate)) }
        }
        readAhead(from: now)
        readStillsAhead(from: now)
        openTwinesAhead(from: now)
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
            for clip in Compositor.clips(of: editor.sequence, at: t) {
                guard let (url, kind) = file(of: clip), kind == .video else { continue }
                cache.prefetch(url, at: seconds(of: clip, at: t))
            }
        }
    }

    /// Has the pictures the playhead is heading into read before they are
    /// due: reading one takes several frames, which were lost each time a
    /// picture first showed. A quarter of a second ahead too, for playing
    /// that starts just before one.
    private func readStillsAhead(from time: Rational) {
        for step in [0.25, 1, 2] {
            let t = time + Rational(seconds: step * editor.playRate, denominator: 1000)
            for clip in Compositor.clips(of: editor.sequence, at: t) {
                guard let (url, kind) = file(of: clip), kind == .image else { continue }
                _ = still(url)
            }
        }
    }

    // MARK: Twine projects

    /// The widest a Twine clip is drawn for the viewer.
    private static let twineSide: CGFloat = 2560

    private func size(of sequence: EditSequence) -> CGSize { CGSize(width: sequence.format.width, height: sequence.format.height) }

    /// A Twine clip's picture at `time`, drawn at the sequence's size
    /// whatever the viewer's, so the export panel's viewer shares it. While
    /// playing, the next third of a second is drawn ahead.
    private func twine(_ clip: Clip, _ url: URL, at time: Rational, in sequence: EditSequence) -> CIImage? {
        var ahead: [Double] = []
        if editor.isPlaying {
            let step = Rational(seconds: editor.playRate, denominator: 1000) * editor.rate.frameDuration
            let count = max(Int(editor.rate.perSecond.seconds / 3), 4)
            ahead = (1...count).map { time + Rational(Int64($0)) * step }.filter { $0 >= clip.start && $0 < clip.end }
                .map { seconds(of: clip, at: $0) }
        }
        switch TwineFrames.shared.frame(url, at: seconds(of: clip, at: time), ahead: ahead, fitting: size(of: sequence),
                                        scale: clip.transform.held.scale, atMost: Self.twineSide) {
        case .picture(let buffer): return CIImage(cvPixelBuffer: buffer)
        case .rough(let buffer):
            drawnRough = true
            return CIImage(cvPixelBuffer: buffer)
        case .coming: return nil
        case .none: return .empty()
        }
    }

    /// Opens the Twine clips the playhead is heading into, and draws their
    /// first moments: the first picture of a project takes up to most of a
    /// second.
    private func openTwinesAhead(from time: Rational) {
        let sequence = editor.sequence
        let showing = Set(Compositor.clips(of: sequence, at: time).map(\.id))
        for step in [0.25, 1, 2] {
            let t = time + Rational(seconds: step * editor.playRate, denominator: 1000)
            for clip in Compositor.clips(of: sequence, at: t) where !showing.contains(clip.id) {
                guard let (url, kind) = file(of: clip), kind == .twine else { continue }
                let first = editor.playRate < 0 ? clip.end - editor.rate.frameDuration : clip.start
                let way = Rational(editor.playRate < 0 ? -1 : 1) * editor.rate.frameDuration
                let moments = (0..<6).map { seconds(of: clip, at: first + Rational(Int64($0)) * way) }
                TwineFrames.shared.prefetch(url, at: moments, fitting: size(of: sequence), scale: clip.transform.held.scale, atMost: Self.twineSide)
            }
        }
    }

    // MARK: Drawing

    /// A clip's file and kind; nil for sound, or a file that cannot be
    /// found.
    private func file(of clip: Clip) -> (URL, MediaKind)? {
        guard !editor.missing.contains(clip.mediaID), let asset = editor.asset(clip.mediaID), asset.kind != .audio,
              let url = editor.viewerURL(of: asset) else { return nil }
        return (url, asset.kind)
    }

    /// The moment of a clip's file shown at `time`, at its speed and either
    /// way round, held inside the file: a transition reaching past the
    /// footage holds the first or last frame (the user, 22 December 2026).
    private func seconds(of clip: Clip, at time: Rational) -> Double {
        let seconds = clip.sourceTime(at: time, frame: editor.rate.frameDuration).seconds
        let length = editor.asset(clip.mediaID)?.info.duration?.seconds ?? .infinity
        return min(max(seconds, 0), max(length - 0.001, 0))
    }

    private func draw(force: Bool = false) {
        guard window != nil, let context, let queue else { return }
        let sequence = shownSequence, time = shownTime
        let format = sequence.format
        let size = metalLayer.drawableSize
        guard size.width > 1, size.height > 1 else { return }
        if !force, drawnTime == time, drawnRange == format.dynamicRange { return }

        // The frame, in drawable pixels: the picture fills the view, which
        // has the sequence's shape.
        let frame = CGRect(origin: .zero, size: size)
        stills.begin()
        smallStills.begin()
        drawnSmall = false
        drawnRough = false
        let backwards = editor.isPlaying && editor.playRate < 0
        let (picture, complete) = Compositor.picture(of: sequence, at: time, frame: frame, twine: { clip in
            // A text is laid over as Twine's graphics are.
            clip.text != nil ? [] : editor.asset(clip.mediaID)?.kind == .twine ? editor.footage[clip.mediaID] ?? [] : nil
        }) { clip, time in
            if let text = clip.text {
                return TextPainter.picture(of: text, density: frame.width / CGFloat(max(format.width, 1)) * clip.transform.held.scale)
            }
            // A missing file shows nothing, and is not waited for.
            guard let (url, kind) = file(of: clip) else { return CIImage.empty() }
            if kind == .image { return still(url) }
            if kind == .twine { return twine(clip, url, at: time, in: sequence) }
            let at = seconds(of: clip, at: time)
            guard let found = cache.frame(url, at: at) else { return nil }
            // Keep the next second coming the way the footage runs.
            cache.prefetch(url, at: at + (clip.isReversed != backwards ? -1 : 1))
            var image = CIImage(cvPixelBuffer: found.buffer)
            if let turn = turn(of: url) { image = image.oriented(Self.orientation(turn)) }
            return image
        }
        // A frame still being read: keep what is on screen (the layer's own
        // black before the first picture), even when made to draw. SwiftUI
        // lays this view out on every playhead move, and drawing what was
        // ready then flashed black or the track underneath. Forgetting the
        // time makes sure the whole picture is drawn once it is in.
        guard complete else {
            drawnTime = nil
            return
        }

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
        drawnTime = time
        drawnProxies = ProxyLibrary.shared.version
        drawnTwines = editor.twineVersion
        drawnFootage = editor.footage
        drawnSequence = sequence
        drawnMedia = editor.project.media
        drawnMissing = editor.missing
        drawnRange = format.dynamicRange
    }

    // MARK: Pictures

    /// Pictures on the timeline, read off the main thread, upright, at most
    /// `stillSide` pixels on their long side. The ones shown lately are
    /// kept: at up to 59 MB each, a long slideshow would fill the memory.
    private var stills = RecentlyUsed<URL, CIImage>(budget: 400 << 20)
    /// Small copies of many more, shown while the whole picture is read, so
    /// a scrub across a slideshow shows each one it passes.
    private var smallStills = RecentlyUsed<URL, CIImage>(budget: 128 << 20)
    private var readingStills = Set<URL>()
    private var readingSmall = Set<URL>()
    /// The picture on screen has a small copy in it: drawn again when the
    /// whole one is in.
    private var drawnSmall = false
    nonisolated private static let stillSide = 3840, smallSide = 960

    /// Lets go of the pictures read; they are read again when shown.
    func forgetStills() {
        stills.removeAll()
        smallStills.removeAll()
    }

    /// The picture at `url`, or its small copy, or nil while neither is in.
    /// Asking has it read: the small copy first, then the whole, two whole
    /// ones at a time, as a fast scrub passes more than anyone looks at.
    private func still(_ url: URL) -> CIImage? {
        if let known = stills.use(url) { return known }
        guard let small = smallStills.use(url) else {
            if readingSmall.insert(url).inserted { read(url, small: true) }
            return nil
        }
        drawnSmall = true
        if readingStills.count < 2, readingStills.insert(url).inserted { read(url, small: false) }
        return small
    }

    private func read(_ url: URL, small: Bool) {
        Task { [weak self] in
            let picture = await Task.detached(priority: .userInitiated) {
                StillPicture.read(url, side: small ? Self.smallSide : Self.stillSide)
            }.value
            guard let self else { return }
            if small { readingSmall.remove(url) } else { readingStills.remove(url) }
            let size = picture?.image.extent.size ?? .zero
            if small, max(size.width, size.height) >= CGFloat(Self.smallSide), let picture {
                smallStills.keep(picture.image, for: url, cost: picture.cost)
            } else {
                // The whole picture, or all there is of a small one. One that
                // cannot be read shows nothing, and is not tried again for
                // every picture drawn.
                stills.keep(picture?.image ?? .empty(), for: url, cost: picture?.cost ?? 0)
            }
            // Read ahead, it is not on screen yet.
            if drawnTime == nil || drawnSmall { draw(force: true) }
        }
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

    /// Reads what is at the playhead again, ready for a scrub or for playing
    /// on, after its frames were let go of.
    func readAgain() {
        for clip in Compositor.clips(of: editor.sequence, at: editor.playhead) {
            guard let (url, kind) = file(of: clip) else { continue }
            switch kind {
            case .video: cache.prefetch(url, at: seconds(of: clip, at: editor.playhead))
            case .twine: _ = twine(clip, url, at: editor.playhead, in: editor.sequence)
            case .image, .audio: _ = still(url)
            }
        }
    }

    func close() {
        displayLink?.invalidate()
        displayLink = nil
    }
}
