import AVFoundation
import Observation
import QuartzCore
import Synchronization
import ThreadMedia
import ThreadModel
import ThreadPlayback

/// Plays the sequence's sound: every heard clip (muted tracks left out, or
/// all but the soloed ones) at its volume and pan, mixed and kept under the
/// ceiling by Twine's limiter (`MixReader`). The picture is the viewer's own
/// (`ViewerNSView`); while this plays at speed its time is the clock the
/// picture follows, so the two stay together. At other speeds and
/// backwards it is silent. While the playhead moves without playing (a
/// scrub, a step, a click on the ruler) it plays a short snippet from there,
/// as Final Cut Pro's audio skimming does, unless that is turned off.
///
/// Nothing that reads files runs on the main thread: reading and handing
/// the sound over happen on `queue`, and the renderer plays it on the
/// synchronizer's clock, the host clock.
@MainActor
final class SoundPlayer {
    private weak var editor: EditorModel?
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private let renderer = AVSampleBufferAudioRenderer()
    private let queue = DispatchQueue(label: "Thread.sound", qos: .userInteractive)
    private let feed: SoundFeed
    private var sources: [SoundSource] = []
    /// Where the heard sound ends, in seconds.
    private var soundEnd = 0.0
    /// What `sources` was last made from.
    private var madeFrom: (EditSequence, [MediaAsset], Set<UUID>)?
    private var isPlaying = false
    /// When, on the host clock, the sound set going is first heard.
    private var heardFrom = 0.0

    /// How far ahead sound is set going, for the reading to be ready.
    private static let lead = 0.08
    /// How long a scrub's snippet is.
    private static let snippet = 0.08

    static let scrubsKey = "ScrubSound"
    /// Whether moving the playhead plays a snippet (Shift-S).
    static var scrubs: Bool {
        get { UserDefaults.standard.object(forKey: scrubsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: scrubsKey) }
    }

    init(editor: EditorModel) {
        self.editor = editor
        feed = SoundFeed(renderer: renderer, queue: queue)
        synchronizer.addRenderer(renderer)
        follow()
        followPlaying()
        followPlayhead()
    }

    /// The sound's time while it plays and has started, for the picture to
    /// follow; nil when silent or past where the sound ends.
    var clock: Rational? {
        guard isPlaying, CACurrentMediaTime() >= heardFrom else { return nil }
        let time = CMTimebaseGetTime(synchronizer.timebase)
        guard time.isNumeric, time.seconds < soundEnd else { return nil }
        return Rational(seconds: time.seconds, denominator: 48000)
    }

    /// Asked to play but not yet heard: the picture waits for it, so the
    /// two start together.
    var isStarting: Bool { isPlaying && CACurrentMediaTime() < heardFrom }

    /// How loud the sound is now on each side, 0 to 1, as heard, and
    /// whether it went over the ceiling, for the meters.
    func level() -> (left: Float, right: Float, over: Bool) {
        let time = CMTimebaseGetTime(synchronizer.timebase)
        guard synchronizer.rate != 0, time.isNumeric else { return (0, 0, false) }
        return feed.level(at: time.seconds)
    }

    // MARK: Following the editor

    private func follow() {
        guard let editor else { return }
        withObservationTracking {
            _ = editor.sequence
            _ = editor.project.media
            _ = editor.missing
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.remake()
                self?.follow()
            }
        }
        remake()
    }

    private func followPlaying() {
        guard let editor else { return }
        withObservationTracking {
            _ = editor.isPlaying
            _ = editor.playRate
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.playingChanged()
                self?.followPlaying()
            }
        }
    }

    private func followPlayhead() {
        guard let editor else { return }
        withObservationTracking {
            _ = editor.playhead
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.scrubbed()
                self?.followPlayhead()
            }
        }
    }

    /// Sound only at speed, forwards.
    private func playingChanged() {
        guard let editor else { return }
        if editor.isPlaying, editor.playRate == 1 {
            start(at: editor.playhead.seconds)
        } else if isPlaying {
            stop()
        }
    }

    /// The playhead moved while not playing: a snippet from there.
    private func scrubbed() {
        guard let editor, !editor.isPlaying, Self.scrubs, !sources.isEmpty else { return }
        let time = editor.playhead.seconds
        guard time < soundEnd else { return }
        feed.begin(sources, from: time, length: Self.snippet)
        setGoing(at: time, lead: 0.02)
    }

    private func start(at time: Double) {
        guard !sources.isEmpty, time < soundEnd else {
            if isPlaying { stop() }
            return
        }
        feed.begin(sources, from: time, length: nil)
        setGoing(at: time, lead: Self.lead)
        isPlaying = true
    }

    /// The synchronizer reaches `time` `lead` seconds from now.
    private func setGoing(at time: Double, lead: Double) {
        let host = CMClockGetTime(CMClockGetHostTimeClock())
        let at = CMTimeAdd(host, CMTime(seconds: lead, preferredTimescale: 1_000_000_000))
        synchronizer.setRate(1, time: CMTime(seconds: time, preferredTimescale: 48000), atHostTime: at)
        heardFrom = CACurrentMediaTime() + lead
    }

    private func stop() {
        isPlaying = false
        synchronizer.rate = 0
        feed.stop()
    }

    func close() {
        stop()
    }

    // MARK: What is heard

    private func remake() {
        guard let editor else { return }
        let sequence = editor.sequence, media = editor.project.media, missing = editor.missing
        if let made = madeFrom, made.0 == sequence, made.1 == media, made.2 == missing { return }
        madeFrom = (sequence, media, missing)
        var made: [SoundSource] = []
        let soloing = sequence.audioTracks.contains(where: \.isSolo)
        for track in sequence.audioTracks where !track.isMuted && (!soloing || track.isSolo) {
            for clip in track.clips where !missing.contains(clip.mediaID) {
                guard let asset = media.first(where: { $0.id == clip.mediaID }), let url = editor.url(of: asset) else { continue }
                made.append(SoundSource(url: url, start: clip.start.seconds, sourceStart: clip.sourceStart.seconds,
                                        duration: clip.duration.seconds, gain: Float(clip.gain), pan: Float(clip.pan)))
            }
        }
        guard made != sources else { return }
        sources = made
        soundEnd = made.map { $0.start + $0.duration }.max() ?? 0
        // Playing on from where the sound is, with the change heard.
        if isPlaying, let editor = self.editor {
            let now = clock?.seconds ?? editor.playhead.seconds
            start(at: now)
        }
    }
}

/// Reads the mix and hands it to the renderer as it asks, all on `queue`,
/// noting each piece's loudness for the meters.
nonisolated private final class SoundFeed: @unchecked Sendable {
    private let renderer: AVSampleBufferAudioRenderer
    private let queue: DispatchQueue
    /// The reading under way; touched only on `queue`.
    private var reading: MixReader?
    /// The loudness of pieces handed over: where each starts and ends, its
    /// peaks and whether it went over. Kept for the last few seconds.
    private let levels = Mutex<[(start: Double, end: Double, left: Float, right: Float, over: Bool)]>([])

    init(renderer: AVSampleBufferAudioRenderer, queue: DispatchQueue) {
        self.renderer = renderer
        self.queue = queue
    }

    /// Drops what was handed over and reads from `from` instead.
    func begin(_ sources: [SoundSource], from: Double, length: Double?) {
        queue.async { [self] in
            halt()
            guard let next = MixReader(sources, from: from, length: length) else { return }
            reading = next
            renderer.requestMediaDataWhenReady(on: queue) { [weak self] in
                guard let self else { return }
                while renderer.isReadyForMoreMediaData {
                    guard reading === next, let piece = next.next() else {
                        renderer.stopRequestingMediaData()
                        return
                    }
                    renderer.enqueue(piece.buffer)
                    levels.withLock { list in
                        list.removeAll { $0.end < piece.time - 3 || $0.start >= piece.time }
                        list.append((piece.time, piece.time + piece.duration, piece.peaks.left, piece.peaks.right, piece.over))
                    }
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in halt() }
    }

    /// The loudest of what is heard around `time`.
    func level(at time: Double) -> (left: Float, right: Float, over: Bool) {
        levels.withLock { list in
            var out: (left: Float, right: Float, over: Bool) = (0, 0, false)
            for l in list where l.end > time - 0.05 && l.start <= time {
                out = (max(out.left, l.left), max(out.right, l.right), out.over || l.over)
            }
            return out
        }
    }

    private func halt() {
        renderer.stopRequestingMediaData()
        reading?.cancel()
        reading = nil
        renderer.flush()
        levels.withLock { $0.removeAll() }
    }
}
