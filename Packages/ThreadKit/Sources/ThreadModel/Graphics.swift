import Foundation

/// Graphics made in Twine for a clip (Add Graphics in Twine): a Twine clip
/// on a track above it. Such a project may show the clip's own footage as
/// part of itself, and then the clip below is hidden while they overlap:
/// kept, and heard, but not drawn. `footage` says which media each Twine
/// project shows, by the Twine media's id. Worked out moment by moment, so
/// it holds through splits, trims and moves of either.
extension EditSequence {
    /// The track graphics for a clip on video track `track` go on: the first
    /// above it free from `start` to `end`, one past the last when none is.
    public func graphicsTrack(above track: Int, from start: Rational, to end: Rational) -> Int {
        let above = videoTracks.indices.filter { $0 > track }
        return above.first { i in
            let t = videoTracks[i]
            return !t.isLocked && !t.isHidden && !t.clips.contains { $0.start < end && start < $0.end }
        } ?? videoTracks.count
    }

    /// When each clip is hidden under graphics that show its footage, in
    /// time order and never overlapping.
    public func hiddenUnderGraphics(_ footage: [UUID: Set<UUID>]) -> [UUID: [Range<Rational>]] {
        guard footage.contains(where: { !$0.value.isEmpty }) else { return [:] }
        var found: [UUID: [Range<Rational>]] = [:]
        for (i, track) in videoTracks.enumerated() where !track.isHidden {
            for clip in track.clips {
                guard let shown = footage[clip.mediaID], !shown.isEmpty else { continue }
                for below in videoTracks[..<i].flatMap(\.clips) where shown.contains(below.mediaID) && below.start < clip.end && clip.start < below.end {
                    found[below.id, default: []].append(max(below.start, clip.start)..<min(below.end, clip.end))
                }
            }
        }
        return found.mapValues { ranges in
            ranges.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { joined, next in
                if let last = joined.last, next.lowerBound <= last.upperBound {
                    joined[joined.count - 1] = last.lowerBound..<max(last.upperBound, next.upperBound)
                } else {
                    joined.append(next)
                }
            }
        }
    }
}
