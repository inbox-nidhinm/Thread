import AVFoundation
import Observation
import ThreadMedia
import ThreadModel

/// Plays the sequence: the timeline built into an `AVMutableComposition`
/// (one composition track per timeline track, clips at their places) with a
/// video composition that stacks the video tracks (V2 over V1) at the
/// sequence's size, rate and colour. HLG and PQ sequences are composed in
/// BT.2020 with their own transfer, so `AVPlayerLayer` shows them as HDR on a
/// screen that can.
///
/// Built again a moment after any change to the sequence or the media; the
/// playhead stays where it was.
@MainActor
final class SequencePlayer {
    let player = AVPlayer()
    private weak var editor: EditorModel?
    /// Each file opened once, by its path.
    private var assets: [URL: AVURLAsset] = [:]
    private var building: Task<Void, Never>?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    /// What the composition was last built from, to skip building the same.
    private var builtFrom: (EditSequence, [MediaAsset])?
    /// The playhead the player last reported, so a report is not sent back
    /// to it as a seek.
    private var reported: Rational?

    init(editor: EditorModel) {
        self.editor = editor
        player.actionAtItemEnd = .pause
        follow()
    }

    // MARK: Following the project

    /// Builds again whenever the sequence or the media change, and seeks
    /// whenever the playhead is moved by hand.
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
        followPlayhead()
        scheduleBuild()
    }

    private func followPlayhead() {
        guard let editor else { return }
        withObservationTracking {
            _ = editor.playhead
            _ = editor.isPlaying
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.playheadChanged()
                self?.followPlayhead()
            }
        }
    }

    private func playheadChanged() {
        guard let editor else { return }
        if editor.isPlaying {
            if player.rate == 0 { startPlaying() }
            return
        }
        if player.rate != 0 { player.pause() }
        if reported == editor.playhead { return }
        seek(to: editor.playhead)
    }

    private func seek(to time: Rational) {
        player.seek(to: time.cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: Playing

    private func startPlaying() {
        guard let editor, player.currentItem != nil else {
            editor?.isPlaying = false
            return
        }
        // From the start again when stopped at the end.
        if editor.playhead >= editor.sequenceEnd { editor.playhead = .zero }
        seek(to: editor.playhead)
        player.play()
        if timeObserver == nil {
            let frame = editor.rate.frameDuration.cmTime
            timeObserver = player.addPeriodicTimeObserver(forInterval: frame, queue: .main) { [weak self] time in
                MainActor.assumeIsolated { self?.report(time) }
            }
        }
    }

    private func report(_ time: CMTime) {
        guard let editor, editor.isPlaying, time.isNumeric else { return }
        let now = Rational(time.value, Int64(time.timescale)).floored(to: editor.rate)
        reported = now
        editor.playhead = now
    }

    private func reachedEnd() {
        guard let editor else { return }
        editor.isPlaying = false
        reported = editor.sequenceEnd
        editor.playhead = editor.sequenceEnd.floored(to: editor.rate)
    }

    func stop() {
        editor?.isPlaying = false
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
        let format = sequence.format
        var layers: [AVVideoCompositionLayerInstruction] = []

        // Video, top track first in the stack.
        for track in sequence.videoTracks.reversed() where !track.isHidden {
            guard let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            var transformSet = false
            var layer = AVVideoCompositionLayerInstruction.Configuration(trackID: target.trackID)
            for clip in track.clips {
                guard let source = await sourceTrack(for: clip, type: .video, media: media) else { continue }
                if Task.isCancelled { return }
                let range = CMTimeRange(start: clip.sourceStart.cmTime, duration: clip.duration.cmTime)
                if (try? target.insertTimeRange(range, of: source.track, at: clip.start.cmTime)) != nil {
                    layer.setTransform(Self.fit(source.size, source.transform, into: format), at: clip.start.cmTime)
                    transformSet = true
                }
            }
            if transformSet {
                layers.append(AVVideoCompositionLayerInstruction(configuration: layer))
            } else {
                composition.removeTrack(target)
            }
        }

        // Sound: every track heard unless muted, or only the soloed ones.
        let soloing = sequence.audioTracks.contains(where: \.isSolo)
        for track in sequence.audioTracks where !track.isMuted && (!soloing || track.isSolo) {
            guard let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            var any = false
            for clip in track.clips {
                guard let source = await sourceTrack(for: clip, type: .audio, media: media) else { continue }
                if Task.isCancelled { return }
                let range = CMTimeRange(start: clip.sourceStart.cmTime, duration: clip.duration.cmTime)
                if (try? target.insertTimeRange(range, of: source.track, at: clip.start.cmTime)) != nil { any = true }
            }
            if !any { composition.removeTrack(target) }
        }
        if Task.isCancelled { return }

        let item: AVPlayerItem?
        if composition.duration > .zero {
            let made = AVPlayerItem(asset: composition)
            if !layers.isEmpty {
                let instruction = AVVideoCompositionInstruction(configuration: .init(
                    backgroundColor: CGColor(gray: 0, alpha: 1), layerInstructions: layers,
                    timeRange: CMTimeRange(start: .zero, duration: composition.duration)))
                let (primaries, transfer, matrix): (String, String, String) = switch format.dynamicRange {
                case .sdr: (AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_709_2)
                case .hlg: (AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoYCbCrMatrix_ITU_R_2020)
                case .pq: (AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_SMPTE_ST_2084_PQ, AVVideoYCbCrMatrix_ITU_R_2020)
                }
                made.videoComposition = AVVideoComposition(configuration: .init(
                    colorPrimaries: primaries, colorTransferFunction: transfer, colorYCbCrMatrix: matrix,
                    frameDuration: format.frameRate.frameDuration.cmTime, instructions: [instruction],
                    renderSize: CGSize(width: format.width, height: format.height)))
            }
            item = made
        } else {
            item = nil
        }
        builtFrom = (sequence, media)
        let wasPlaying = editor.isPlaying
        player.replaceCurrentItem(with: item)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let item {
            endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reachedEnd() }
            }
        }
        reported = nil
        seek(to: editor.playhead)
        if wasPlaying, item != nil { player.play() }
    }

    private struct Source {
        let track: AVAssetTrack
        let size: CGSize
        let transform: CGAffineTransform
    }

    private func sourceTrack(for clip: Clip, type: AVMediaType, media: [MediaAsset]) async -> Source? {
        guard let editor, let asset = media.first(where: { $0.id == clip.mediaID }), let url = editor.url(of: asset) else { return nil }
        let file = assets[url] ?? AVURLAsset(url: url)
        assets[url] = file
        guard let track = try? await file.loadTracks(withMediaType: type).first else { return nil }
        guard type == .video else { return Source(track: track, size: .zero, transform: .identity) }
        let (size, transform) = (try? await track.load(.naturalSize, .preferredTransform)) ?? (.zero, .identity)
        return Source(track: track, size: size, transform: transform)
    }

    /// A clip's picture turned upright as its file says and fitted inside the
    /// sequence's frame, centred, as Premiere Pro's Scale to Frame Size does.
    private static func fit(_ size: CGSize, _ transform: CGAffineTransform, into format: SequenceFormat) -> CGAffineTransform {
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        guard shown.width > 0, shown.height > 0 else { return transform }
        let frame = CGSize(width: format.width, height: format.height)
        let scale = min(frame.width / shown.width, frame.height / shown.height)
        let upright = transform.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
        return upright
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (frame.width - shown.width * scale) / 2,
                                             y: (frame.height - shown.height * scale) / 2))
    }

    func close() {
        building?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }
}

extension Rational {
    /// As Core Media counts time, exactly.
    var cmTime: CMTime {
        guard denominator <= Int64(Int32.max) else { return CMTime(seconds: seconds, preferredTimescale: 600 * 1001) }
        return CMTime(value: numerator, timescale: Int32(denominator))
    }
}
