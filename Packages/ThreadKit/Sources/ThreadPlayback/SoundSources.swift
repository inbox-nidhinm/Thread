import Foundation
import ThreadModel

extension EditSequence {
    /// What is heard: every clip on the audio tracks, muted tracks left out,
    /// or all but the soloed ones while any is soloed, at its volume. Clips
    /// whose file `url` cannot give are left out. Playback and export both
    /// hear this.
    public func soundSources(url: (UUID) -> URL?) -> [SoundSource] {
        var made: [SoundSource] = []
        let soloing = audioTracks.contains(where: \.isSolo)
        for track in audioTracks where !track.isMuted && (!soloing || track.isSolo) {
            for clip in track.clips {
                guard let file = url(clip.mediaID) else { continue }
                made.append(SoundSource(url: file, start: clip.start.seconds, sourceStart: clip.sourceStart.seconds,
                                        duration: clip.duration.seconds, gain: Float(clip.volume)))
            }
        }
        return made
    }
}
