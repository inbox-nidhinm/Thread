import Foundation

/// Speed, reversing and freeze frames. A clip at another speed shows the
/// same footage over a different length; slowing it down pushes what comes
/// after it later on every unlocked track, and speeding it up pulls it back,
/// as Final Cut Pro does (the user, 22 December 2026).
extension EditSequence {
    /// The slowest and fastest a clip can play: 1% and 1000%.
    public static let speeds = Rational(1, 100)...Rational(10)

    /// Sets the clips' speed (and their linked clips'), keeping the footage
    /// each shows: its length becomes the footage over the speed, in whole
    /// frames, and what follows moves by the change. Freeze frames are left
    /// as they are.
    public mutating func setSpeed(_ ids: Set<UUID>, _ speed: Rational, rate: FrameRate) {
        let speed = min(max(speed, Self.speeds.lowerBound), Self.speeds.upperBound)
        var done = Set<UUID>()
        // Latest first, so a change never moves a clip still to do.
        let order = ids.compactMap { clip($0) }.sorted { $1.start < $0.start }
        for first in order where !done.contains(first.id) {
            let group = withLinked([first.id]).filter { id in
                place(of: id).map { !tracks($0.kind)[$0.track].isLocked } ?? false
            }
            done.formUnion(group)
            guard let grabbed = group.compactMap({ clip($0) }).filter({ !$0.isFreeze }).max(by: { $0.duration < $1.duration }),
                  grabbed.speed != speed else { continue }
            let length = max((grabbed.sourceLength / speed).rounded(to: rate), rate.frameDuration)
            let change = length - grabbed.duration
            let point = grabbed.end
            for id in group {
                guard let p = place(of: id) else { continue }
                withTracks(p.kind) { tracks in
                    var clip = tracks[p.track].clips[p.index]
                    guard !clip.isFreeze else { return }
                    let footage = clip.sourceLength
                    clip.speed = speed
                    let own = max((footage / speed).rounded(to: rate), rate.frameDuration)
                    // Reversed footage is kept from its end: trim as an end.
                    let start = clip.sourceStart
                    clip.duration = own
                    if clip.isReversed { clip.sourceStart = start + footage - clip.sourceLength }
                    tracks[p.track].clips[p.index] = clip
                }
            }
            shiftAfter(group, point: point, by: change)
        }
    }

    /// Plays the clips (and their linked clips) backwards, or forwards
    /// again: the same footage, the other way round.
    public mutating func setReversed(_ ids: Set<UUID>, _ on: Bool) {
        updateClips(withLinked(ids)) { $0.isReversed = on }
    }

    /// The length of a freeze frame: 2 seconds, as Final Cut Pro's.
    public static let freezeLength = Rational(2)

    /// Cuts the picture clip at `time` and puts a freeze of the frame there
    /// in, `length` long, pushing everything from `time` on later on every
    /// unlocked track (the user, 22 December 2026). Returns the freeze
    /// frame's id.
    @discardableResult
    public mutating func freezeFrame(_ id: UUID, at time: Rational, length: Rational = EditSequence.freezeLength,
                                     rate: FrameRate) -> UUID? {
        guard let p = place(of: id), p.kind == .video, !tracks(.video)[p.track].isLocked else { return nil }
        let clip = tracks(.video)[p.track].clips[p.index]
        let time = time.floored(to: rate)
        guard clip.start <= time, time < clip.end else { return nil }
        let frame = max(clip.sourceTime(at: time, frame: rate.frameDuration), .zero)
        openGap(at: time, length: length)
        let freeze = Clip(mediaID: clip.mediaID, start: time, sourceStart: frame, duration: length, speed: .zero,
                          transform: clip.transform)
        put(freeze, .video, track: p.track)
        return freeze.id
    }

    /// Moves what comes after a changed clip by `change`: on a track holding
    /// one of `group`, the clips after it; elsewhere, those starting at or
    /// after `point`. Pulling back is held where a clip that stays is in
    /// the way, as the ripple trim is.
    private mutating func shiftAfter(_ group: Set<UUID>, point: Rational, by change: Rational) {
        var change = change
        var moving: [ClipPlace] = []
        for kind in [TrackKind.video, .audio] {
            for (t, track) in tracks(kind).enumerated() where !track.isLocked {
                let own = track.clips.lastIndex { group.contains($0.id) }
                var lastStaying = Rational.zero
                var firstMoving: Rational?
                for (i, clip) in track.clips.enumerated() where !group.contains(clip.id) {
                    let moves = own.map { i > $0 } ?? (clip.start >= point)
                    if moves {
                        moving.append(ClipPlace(kind: kind, track: t, index: i))
                        firstMoving = firstMoving.map { min($0, clip.start) } ?? clip.start
                    } else {
                        lastStaying = max(lastStaying, clip.end)
                    }
                }
                // Behind a changed clip, what follows moves with its end, so
                // nothing can meet; elsewhere it must not reach what stays.
                if own == nil, let firstMoving { change = max(change, lastStaying - firstMoving) }
            }
        }
        guard change != .zero else { return }
        for p in moving {
            withTracks(p.kind) { $0[p.track].clips[p.index].start = $0[p.track].clips[p.index].start + change }
        }
    }
}
