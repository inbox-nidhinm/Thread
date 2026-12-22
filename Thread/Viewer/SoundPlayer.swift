import AVFoundation
import Observation
import QuartzCore
import ThreadMedia
import ThreadModel
import ThreadPlayback

/// Plays the sequence's sound: every heard clip (muted tracks left out, or
/// all but the soloed ones) at its volume, mixed and kept under the
/// ceiling by Twine's limiter (`MixReader`). The picture is the viewer's own
/// (`ViewerNSView`); while this plays at speed its time is the clock the
/// picture follows, so the two stay together. At other speeds and
/// backwards it is silent. While the playhead moves without playing (a
/// scrub, a step, a click on the ruler) it plays a short snippet from there
/// (`ScrubSound`), unless that is turned off.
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
    private let scrub = ScrubSound()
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

    /// Whether moving the playhead plays a snippet (Shift-S).
    static var scrubs: Bool {
        get { AppSettings.shared.scrubsSound }
        set { AppSettings.shared.scrubsSound = newValue }
    }

    init(editor: EditorModel) {
        self.editor = editor
        feed = SoundFeed(renderer: renderer, queue: queue)
        synchronizer.addRenderer(renderer)
        follow()
        finishMaking()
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

    // MARK: Following the editor

    private func follow() {
        guard let editor else { return }
        withObservationTracking {
            _ = editor.sequence
            _ = editor.project.media
            _ = editor.missing
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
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
            // Before anything asks whether there is sound: an edit made this
            // moment may not have been noticed yet.
            remake()
            finishMaking()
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
        scrub.move(to: time, in: sources)
    }

    private func start(at time: Double) {
        guard !sources.isEmpty, time < soundEnd else {
            if isPlaying { stop() }
            return
        }
        scrub.stop()
        feed.begin(sources, from: time)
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
        making?.task.cancel()
        making = nil
        scrub.stop()
        stop()
    }

    // MARK: What is heard

    /// The list of what is heard, being made in the background, and the way
    /// to make it at once.
    private var making: (task: Task<Void, Never>, now: @Sendable () -> [SoundSource])?

    /// Makes the list again if anything it comes from changed. In the
    /// background, as it goes through every clip after every edit, and asks
    /// the disk where the files are.
    private func remake() {
        guard let editor else { return }
        let sequence = editor.sequence, media = editor.project.media, missing = editor.missing
        if let made = madeFrom, made.0 == sequence, made.1 == media, made.2 == missing { return }
        madeFrom = (sequence, media, missing)
        let placement = editor.placement
        let list: @Sendable () -> [SoundSource] = {
            sequence.soundSources { id in
                guard !missing.contains(id), let asset = media.first(where: { $0.id == id }) else { return nil }
                return placement?.url(for: asset.storage)
            }
        }
        making?.task.cancel()
        making = (Task { [weak self] in
            let made = await Task.detached(priority: .userInitiated, operation: list).value
            guard !Task.isCancelled, let self else { return }
            making = nil
            hear(made)
        }, list)
    }

    /// Finishes a list still being made: playing starts with the last edit
    /// heard.
    private func finishMaking() {
        guard let making else { return }
        making.task.cancel()
        self.making = nil
        hear(making.now())
    }

    private func hear(_ made: [SoundSource]) {
        guard made != sources else { return }
        sources = made
        soundEnd = made.map { $0.start + $0.duration }.max() ?? 0
        // Playing on from where the sound is, with the change heard.
        if isPlaying, let editor {
            let now = clock?.seconds ?? editor.playhead.seconds
            start(at: now)
        }
    }
}

/// Reads the mix and hands it to the renderer as it asks, all on `queue`.
nonisolated private final class SoundFeed: @unchecked Sendable {
    private let renderer: AVSampleBufferAudioRenderer
    private let queue: DispatchQueue
    /// The reading under way; touched only on `queue`.
    private var reading: MixReader?

    init(renderer: AVSampleBufferAudioRenderer, queue: DispatchQueue) {
        self.renderer = renderer
        self.queue = queue
    }

    /// Drops what was handed over and reads from `from` instead.
    func begin(_ sources: [SoundSource], from: Double) {
        queue.async { [self] in
            halt()
            guard let next = MixReader(sources, from: from) else { return }
            reading = next
            renderer.requestMediaDataWhenReady(on: queue) { [weak self] in
                guard let self else { return }
                while renderer.isReadyForMoreMediaData {
                    guard reading === next, let piece = next.next() else {
                        renderer.stopRequestingMediaData()
                        return
                    }
                    renderer.enqueue(piece.buffer)
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in halt() }
    }

    private func halt() {
        renderer.stopRequestingMediaData()
        reading?.cancel()
        reading = nil
        renderer.flush()
    }
}
