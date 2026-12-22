import Foundation

/// Edits that push and pull the rest of the sequence: insert, ripple delete
/// and closing a gap. Like the ripple trim they act on every unlocked track,
/// so picture and sound further on stay in sync; locked tracks stay put.
extension EditSequence {
    /// Opens `length` of empty time at `time` on every unlocked track:
    /// clips across it are cut there (the halves after the cut stay linked
    /// to each other), and everything from it on moves later.
    public mutating func openGap(at time: Rational, length: Rational) {
        guard length > .zero else { return }
        let across = Set(allClips.filter { $0.start < time && time < $0.end }.map(\.id))
        if !across.isEmpty { split(across, at: time) }
        shiftAll(from: time, by: length)
    }

    /// Puts clips in as an insert: room is made at the earliest start for
    /// the whole run of them, then they go in.
    public mutating func insert(_ clips: [(Clip, TrackKind, Int)]) {
        guard let start = clips.map(\.0.start).min(), let end = clips.map(\.0.end).max() else { return }
        openGap(at: start, length: end - start)
        for (clip, kind, track) in clips {
            ensureTracks(kind, count: track + 1)
            put(clip, kind, track: track)
        }
    }

    /// Takes clips out (and the clips linked to them) and closes the time
    /// they leave: everything after moves earlier on every unlocked track,
    /// as far as the clips that stay on each track allow.
    public mutating func rippleDelete(_ ids: Set<UUID>) {
        let linked = withLinked(ids)
        let all = Set((videoTracks + audioTracks).filter { !$0.isLocked }
            .flatMap { $0.clips.lazy.map(\.id).filter(linked.contains) })
        guard !all.isEmpty else { return }
        // The stretches of time the clips covered, joined where they touch
        // or overlap, latest first so earlier ones keep their times.
        var spans: [(Rational, Rational)] = []
        for clip in allClips.filter({ all.contains($0.id) }).sorted(by: { $0.start < $1.start }) {
            if let last = spans.last, clip.start <= last.1 {
                spans[spans.count - 1].1 = max(last.1, clip.end)
            } else {
                spans.append((clip.start, clip.end))
            }
        }
        remove(all)
        for (start, end) in spans.reversed() { pullBack(from: end, by: end - start) }
    }

    /// Cuts a stretch of time out of every unlocked track and closes it:
    /// clips across its ends are cut there, what is inside goes, and what
    /// follows moves earlier by the whole stretch, so picture and sound stay
    /// in sync. Only what is inside goes, never a clip linked to it outside.
    public mutating func removeRange(_ range: Range<Rational>) {
        let start = max(range.lowerBound, .zero), end = range.upperBound
        guard start < end else { return }
        for time in [end, start] {
            let across = clips(at: time)
            if !across.isEmpty { split(across, at: time) }
        }
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices where !tracks[t].isLocked {
                    tracks[t].clips.removeAll { $0.start >= start && $0.end <= end }
                }
            }
        }
        pullBack(from: end, by: end - start)
    }

    /// Closes the empty time around `time` on one track: the gap from the
    /// clip before it to the clip after, pulled back on every unlocked
    /// track as far as each allows. Nothing happens when `time` is inside a
    /// clip or after the last one.
    public mutating func closeGap(at time: Rational, _ kind: TrackKind, track: Int) {
        guard tracks(kind).indices.contains(track) else { return }
        let clips = tracks(kind)[track].clips
        guard !clips.contains(where: { $0.start <= time && time < $0.end }),
              let next = clips.first(where: { $0.start > time }) else { return }
        let start = clips.last(where: { $0.end <= time })?.end ?? .zero
        pullBack(from: next.start, by: next.start - start)
    }

    /// The gap a `closeGap` at `time` would close, if any.
    public func gap(at time: Rational, _ kind: TrackKind, track: Int) -> (Rational, Rational)? {
        guard tracks(kind).indices.contains(track) else { return nil }
        let clips = tracks(kind)[track].clips
        guard time >= .zero, !clips.contains(where: { $0.start <= time && time < $0.end }),
              let next = clips.first(where: { $0.start > time }) else { return nil }
        return (clips.last(where: { $0.end <= time })?.end ?? .zero, next.start)
    }

    // MARK: Moving the rest

    /// Every clip on an unlocked track starting at or after `time`.
    private func clipsFrom(_ time: Rational) -> [ClipPlace] {
        var found: [ClipPlace] = []
        for kind in [TrackKind.video, .audio] {
            for (t, track) in tracks(kind).enumerated() where !track.isLocked {
                for (i, clip) in track.clips.enumerated() where clip.start >= time {
                    found.append(ClipPlace(kind: kind, track: t, index: i))
                }
            }
        }
        return found
    }

    private mutating func shiftAll(from time: Rational, by offset: Rational) {
        for p in clipsFrom(time) {
            withTracks(p.kind) { $0[p.track].clips[p.index].start = $0[p.track].clips[p.index].start + offset }
        }
    }

    /// Moves everything from `time` on earlier by up to `amount`: held on
    /// each unlocked track by the last clip there that stays.
    private mutating func pullBack(from time: Rational, by amount: Rational) {
        var amount = amount
        for kind in [TrackKind.video, .audio] {
            for track in tracks(kind) where !track.isLocked {
                guard let first = track.clips.first(where: { $0.start >= time }) else { continue }
                let staying = track.clips.filter { $0.start < time }.map(\.end).max() ?? .zero
                amount = min(amount, first.start - staying)
            }
        }
        guard amount > .zero else { return }
        shiftAll(from: time, by: Rational.zero - amount)
    }
}
