import AVFoundation
import Observation
import ThreadMedia
import ThreadModel

/// Plays the sequence's sound: the audio tracks built into an
/// `AVMutableComposition` (muted tracks left out, or all but the soloed
/// ones). The picture is the viewer's own (`ViewerNSView`), drawn from
/// decoded frames; while this plays at speed, its time is the clock the
/// picture follows, so the two stay together. At other speeds and
/// backwards it is silent and the viewer keeps its own time.
///
/// Built again a moment after any change to the sequence or the media.
@MainActor
final class SoundPlayer {
    let player = AVPlayer()
    private weak var editor: EditorModel?
    /// Each file opened once, by its path.
    private var assets: [URL: AVURLAsset] = [:]
    private var building: Task<Void, Never>?
    /// What the composition was last built from, to skip building the same.
    private var builtFrom: (EditSequence, [MediaAsset])?
    private var hasSound = false

    init(editor: EditorModel) {
        self.editor = editor
        player.actionAtItemEnd = .pause
        follow()
    }

    /// The sound's time while it plays and has started, for the picture to
    /// follow; nil when silent.
    var clock: Rational? {
        guard hasSound, player.timeControlStatus == .playing else { return nil }
        let time = player.currentTime()
        guard time.isNumeric else { return nil }
        return Rational(time.value, Int64(time.timescale))
    }

    /// Asked to play but not yet heard: the picture waits for it, so the
    /// two start together.
    var isStarting: Bool {
        hasSound && player.rate != 0 && player.timeControlStatus != .playing
            && player.currentTime() < (player.currentItem?.duration ?? .zero)
    }

    // MARK: Following the project

    private func follow() {
        guard let editor else { return }
        withObservationTracking {
            _ = editor.sequence
            _ = editor.project.media
            _ = editor.missing
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.scheduleBuild()
                self?.follow()
            }
        }
        followPlaying()
        scheduleBuild()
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

    /// Sound only at speed, forwards.
    private func playingChanged() {
        guard let editor else { return }
        if editor.isPlaying, editor.playRate == 1, hasSound {
            player.seek(to: editor.playhead.cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        } else {
            player.pause()
        }
    }

    func stop() {
        player.pause()
    }

    // MARK: Building

    private func scheduleBuild() {
        building?.cancel()
        building = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            await self?.build()
        }
    }

    private func build() async {
        guard let editor else { return }
        let sequence = editor.sequence
        let media = editor.project.media
        if let built = builtFrom, built.0 == sequence, built.1 == media { return }
        let composition = AVMutableComposition()

        // Every track heard unless muted, or only the soloed ones.
        let soloing = sequence.audioTracks.contains(where: \.isSolo)
        for track in sequence.audioTracks where !track.isMuted && (!soloing || track.isSolo) {
            guard let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            var any = false
            for clip in track.clips {
                guard let source = await soundTrack(for: clip, media: media) else { continue }
                if Task.isCancelled { return }
                let range = CMTimeRange(start: clip.sourceStart.cmTime, duration: clip.duration.cmTime)
                if (try? target.insertTimeRange(range, of: source, at: clip.start.cmTime)) != nil { any = true }
            }
            if !any { composition.removeTrack(target) }
        }
        if Task.isCancelled { return }

        builtFrom = (sequence, media)
        hasSound = composition.duration > .zero
        player.replaceCurrentItem(with: hasSound ? AVPlayerItem(asset: composition) : nil)
        playingChanged()
    }

    private func soundTrack(for clip: Clip, media: [MediaAsset]) async -> AVAssetTrack? {
        guard let editor, let asset = media.first(where: { $0.id == clip.mediaID }), let url = editor.url(of: asset) else { return nil }
        let file = assets[url] ?? AVURLAsset(url: url)
        assets[url] = file
        return try? await file.loadTracks(withMediaType: .audio).first
    }

    func close() {
        building?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

extension Rational {
    /// As Core Media counts time, exactly.
    var cmTime: CMTime {
        guard denominator <= Int64(Int32.max) else { return CMTime(seconds: seconds, preferredTimescale: 600 * 1001) }
        return CMTime(value: numerator, timescale: Int32(denominator))
    }
}
