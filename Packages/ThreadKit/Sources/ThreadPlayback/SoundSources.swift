import Foundation
import ThreadModel

extension EditSequence {
    /// What is heard: every clip on the audio tracks, muted tracks left out,
    /// or all but the soloed ones while any is soloed, at its volume and
    /// speed. Clips whose file `url` cannot give are left out. A sound clip
    /// linked to a picture with a transition at the same edge crossfades
    /// there (reaching into its file's spare sound past the cut, silence
    /// where there is none), or fades from or to nothing at a lone edge.
    /// Playback and export both hear this.
    public func soundSources(url: (UUID) -> URL?) -> [SoundSource] {
        // Each picture transition's stretch before and after its edge, on the
        // sound linked to the clips it joins.
        var rises: [UUID: (before: Rational, after: Rational)] = [:]
        var falls: [UUID: (before: Rational, after: Rational)] = [:]
        let transitions = videoTracks.flatMap(\.placedTransitions)
        if !transitions.isEmpty {
            // The sound clips by their link, gathered once.
            var sounds: [UUID: [Clip]] = [:]
            for track in audioTracks {
                for clip in track.clips { if let link = clip.linkID { sounds[link, default: []].append(clip) } }
            }
            for placed in transitions {
                if let out = placed.outgoing, let link = out.linkID {
                    for sound in sounds[link] ?? [] where sound.end == out.end {
                        falls[sound.id] = (out.end - placed.range.lowerBound, placed.range.upperBound - out.end)
                    }
                }
                if let into = placed.incoming, let link = into.linkID {
                    for sound in sounds[link] ?? [] where sound.start == into.start {
                        rises[sound.id] = (into.start - placed.range.lowerBound, placed.range.upperBound - into.start)
                    }
                }
            }
        }
        // Each file is asked for once: finding one asks the disk, and
        // thousands of clips can share it.
        var files: [UUID: URL?] = [:]
        var made: [SoundSource] = []
        let soloing = audioTracks.contains(where: \.isSolo)
        for track in audioTracks where !track.isMuted && (!soloing || track.isSolo) {
            for (i, original) in track.clips.enumerated() where !original.isFreeze {
                if files[original.mediaID] == nil { files[original.mediaID] = .some(url(original.mediaID)) }
                guard let file = files[original.mediaID] ?? nil else { continue }
                var clip = original
                var fadeIn = Rational.zero, fadeOut = Rational.zero
                // A reversed clip keeps to its own footage.
                if let rise = rises[clip.id] {
                    let reach = clip.isReversed ? .zero : min(rise.before, clip.headRoom(file: nil) ?? .zero)
                    clip.trimStart(Rational.zero - reach)
                    fadeIn = reach + rise.after
                }
                if let fall = falls[clip.id] {
                    let reach = clip.isReversed ? .zero : fall.after
                    clip.trimEnd(reach)
                    fadeOut = fall.before + reach
                }
                // The soft fade, at each end that is a real edge: not where a
                // transition fades already, nor at a split in a sound that
                // simply runs on, which would dip there.
                let soft = min(softFade, original.duration / Rational(2))
                if rises[clip.id] == nil, i == 0 || !track.clips[i - 1].runsOn(into: original) { fadeIn = soft }
                if falls[clip.id] == nil, i == track.clips.count - 1 || !original.runsOn(into: track.clips[i + 1]) { fadeOut = soft }
                made.append(SoundSource(url: file, start: clip.start.seconds, sourceStart: max(clip.sourceStart.seconds, 0),
                                        duration: clip.duration.seconds, gain: Float(clip.volume), speed: clip.speed.seconds,
                                        reversed: clip.isReversed, fadeIn: fadeIn.seconds, fadeOut: fadeOut.seconds))
            }
        }
        return made
    }
}

private extension Clip {
    /// Whether `next` carries on this clip's sound with nothing between, as
    /// the two halves of a split do.
    func runsOn(into next: Clip) -> Bool {
        end == next.start && mediaID == next.mediaID && speed == next.speed && volume == next.volume
            && isReversed == next.isReversed && !isFreeze && !next.isFreeze
            && (isReversed ? next.sourceEnd == sourceStart : sourceEnd == next.sourceStart)
    }
}
