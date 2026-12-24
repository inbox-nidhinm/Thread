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
        changeSpeed(ids, rate: rate, typed: nil) { _ in speed }
    }

    /// Makes the clips last `length`, by the speed that fits the footage
    /// each shows into it (the user, 23 December 2026). Their linked clips
    /// take the same speed.
    public mutating func setDuration(_ ids: Set<UUID>, _ length: Rational, rate: FrameRate) {
        let length = max(length.rounded(to: rate), rate.frameDuration)
        changeSpeed(ids, rate: rate, typed: length) { $0.sourceLength / length }
    }

    private mutating func changeSpeed(_ ids: Set<UUID>, rate: FrameRate, typed: Rational?, to speedOf: (Clip) -> Rational) {
        var done = Set<UUID>()
        // Latest first, so a change never moves a clip still to do.
        let order = ids.compactMap { clip($0) }.sorted { $1.start < $0.start }
        for first in order where !done.contains(first.id) && first.hasSpeed {
            let speed = min(max(speedOf(first), Self.speeds.lowerBound), Self.speeds.upperBound)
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
                    clip.typedDuration = typed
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
        updateClips(withLinked(ids)) { if $0.text == nil { $0.isReversed = on } }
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

extension Clip {
    /// Whether it plays at a speed: a freeze frame and a text do not.
    public var hasSpeed: Bool { !isFreeze && text == nil }

    /// The speed at which the footage the clip shows lasts `length`. Nil
    /// when that is slower or faster than a clip can play.
    public func speed(lasting length: Rational) -> Rational? {
        guard !isFreeze, length > .zero else { return nil }
        let speed = sourceLength / length
        return EditSequence.speeds.contains(speed) ? speed : nil
    }

    /// Whether the clip's length is the one typed for it, rather than what
    /// its footage, speed and trims come to.
    public var hasTypedDuration: Bool { typedDuration == duration }
}
