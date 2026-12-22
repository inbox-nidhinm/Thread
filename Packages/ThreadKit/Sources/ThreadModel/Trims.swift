import Foundation

/// The trims of Final Cut Pro's Trim tool and Premiere Pro's trim tools:
/// ripple, roll, slip and slide. Like the plain trim, each takes linked
/// clips along (unless `alone`), never lets a clip go shorter than `least`
/// or past its file (`length`, by media id; nil for pictures, which have no
/// end), and is held, not refused, where it would break a rule.
extension EditSequence {
    private func isLocked(_ p: ClipPlace) -> Bool { tracks(p.kind)[p.track].isLocked }

    private func clipAt(_ p: ClipPlace) -> Clip { tracks(p.kind)[p.track].clips[p.index] }

    private mutating func setClip(_ clip: Clip, at p: ClipPlace) {
        withTracks(p.kind) { $0[p.track].clips[p.index] = clip }
    }

    /// The clip on the same track whose start is exactly this clip's end.
    private func touchingAfter(_ p: ClipPlace) -> ClipPlace? {
        let clips = tracks(p.kind)[p.track].clips
        guard p.index + 1 < clips.count, clips[p.index + 1].start == clips[p.index].end else { return nil }
        return ClipPlace(kind: p.kind, track: p.track, index: p.index + 1)
    }

    /// The clip on the same track whose end is exactly this clip's start.
    private func touchingBefore(_ p: ClipPlace) -> ClipPlace? {
        let clips = tracks(p.kind)[p.track].clips
        guard p.index > 0, clips[p.index - 1].end == clips[p.index].start else { return nil }
        return ClipPlace(kind: p.kind, track: p.track, index: p.index - 1)
    }

    private func group(_ id: UUID, alone: Bool) -> [ClipPlace] {
        (alone ? [id] : withLinked([id])).compactMap { place(of: $0) }.filter { !isLocked($0) }
    }

    // MARK: Ripple

    /// Trims one end of a clip and moves everything after it on every
    /// unlocked track by the same amount, so no gap opens or closes: Final
    /// Cut Pro's ripple. Trimming the start keeps the clip where it is and
    /// takes or gives frames at its head. Held where a moved clip would land
    /// on one that stays.
    public mutating func ripple(_ id: UUID, _ edge: ClipEdge, by offset: Rational, least: Rational, alone: Bool = false,
                                length: (UUID) -> Rational?) {
        let trimmed = group(id, alone: alone)
        guard let grabbed = place(of: id), !isLocked(grabbed) else { return }
        let trimmedIDs = Set(trimmed.map { clipAt($0).id })
        let point = clipAt(grabbed).end

        // The length change: an end moved right lengthens, a start moved
        // right shortens.
        var change = edge == .end ? offset : Rational.zero - offset
        // What the clips allow.
        for p in trimmed {
            let clip = clipAt(p)
            let file = length(clip.mediaID)
            switch edge {
            case .end:
                change = max(change, least - clip.duration)
                if let file { change = min(change, file - clip.sourceStart - clip.duration) }
            case .start:
                // Shortening: at most down to `least`. Lengthening: back to
                // the file's start.
                change = max(change, least - clip.duration)
                change = min(change, clip.sourceStart)
            }
        }
        // What the clips that stay allow, when closing up.
        var moving: [ClipPlace] = []
        for kind in [TrackKind.video, .audio] {
            for (t, track) in tracks(kind).enumerated() where !track.isLocked {
                // On a track with a trimmed clip, the clips after it move;
                // elsewhere, those that start at or after the grabbed end.
                let own = track.clips.firstIndex { trimmedIDs.contains($0.id) }
                let from = own.map { track.clips[$0].end } ?? point
                var lastStaying = Rational.zero
                var firstMoving: Rational?
                for (i, clip) in track.clips.enumerated() where !trimmedIDs.contains(clip.id) {
                    if clip.start >= from {
                        moving.append(ClipPlace(kind: kind, track: t, index: i))
                        firstMoving = firstMoving.map { min($0, clip.start) } ?? clip.start
                    } else {
                        lastStaying = max(lastStaying, clip.end)
                    }
                }
                // Behind a trimmed clip, the clips after it move with its end,
                // so nothing can meet; elsewhere they must not reach the
                // clips that stay.
                if own == nil, let firstMoving { change = max(change, lastStaying - firstMoving) }
            }
        }
        guard change != .zero else { return }
        for p in trimmed {
            var clip = clipAt(p)
            switch edge {
            case .end:
                clip.duration = clip.duration + change
            case .start:
                clip.sourceStart = clip.sourceStart - change
                clip.duration = clip.duration + change
            }
            setClip(clip, at: p)
        }
        for p in moving {
            var clip = clipAt(p)
            clip.start = clip.start + change
            setClip(clip, at: p)
        }
    }

    // MARK: Roll

    /// Moves the cut between a clip and the one touching its end: one gets
    /// longer by what the other loses, and nothing else moves. Linked clips
    /// roll their own cuts, or just trim where they have no neighbour.
    public mutating func roll(_ id: UUID, by offset: Rational, least: Rational, alone: Bool = false,
                              length: (UUID) -> Rational?) {
        var pairs: [(ClipPlace, ClipPlace?)] = []
        for p in group(id, alone: alone) {
            pairs.append((p, touchingAfter(p).flatMap { isLocked($0) ? nil : $0 }))
        }
        guard !pairs.isEmpty else { return }
        // The clips linked to the one after the cut that have nothing before
        // them to roll with (a video's sound after silence): their starts
        // move alone.
        var starts: [ClipPlace] = []
        if !alone, let first = pairs.first, let right = first.1 {
            let paired = Set(pairs.compactMap { $0.1.map { clipAt($0).id } })
            starts = withLinked([clipAt(right).id]).subtracting(paired).compactMap { place(of: $0) }
                .filter { !isLocked($0) && touchingBefore($0) == nil }
        }
        var offset = offset
        for p in starts {
            let clip = clipAt(p)
            offset = min(offset, clip.duration - least)
            offset = max(offset, Rational.zero - clip.sourceStart)
            let clips = tracks(p.kind)[p.track].clips
            offset = max(offset, (p.index > 0 ? clips[p.index - 1].end : .zero) - clip.start)
        }
        for (l, r) in pairs {
            let left = clipAt(l)
            offset = max(offset, least - left.duration)
            if let file = length(left.mediaID) { offset = min(offset, file - left.sourceStart - left.duration) }
            if let r {
                let right = clipAt(r)
                offset = min(offset, right.duration - least)
                offset = max(offset, Rational.zero - right.sourceStart)
            } else {
                let clips = tracks(l.kind)[l.track].clips
                if l.index + 1 < clips.count { offset = min(offset, clips[l.index + 1].start - left.end) }
            }
        }
        guard offset != .zero else { return }
        for p in starts {
            var clip = clipAt(p)
            clip.start = clip.start + offset
            clip.sourceStart = clip.sourceStart + offset
            clip.duration = clip.duration - offset
            setClip(clip, at: p)
        }
        for (l, r) in pairs {
            var left = clipAt(l)
            left.duration = left.duration + offset
            setClip(left, at: l)
            if let r {
                var right = clipAt(r)
                right.start = right.start + offset
                right.sourceStart = right.sourceStart + offset
                right.duration = right.duration - offset
                setClip(right, at: r)
            }
        }
    }

    // MARK: Slip

    /// Moves what a clip shows inside it, keeping its place and length: a
    /// later or earlier part of the file. Linked clips slip together.
    public mutating func slip(_ id: UUID, by offset: Rational, alone: Bool = false, length: (UUID) -> Rational?) {
        let places = group(id, alone: alone)
        guard !places.isEmpty else { return }
        var offset = offset
        for p in places {
            let clip = clipAt(p)
            offset = max(offset, Rational.zero - clip.sourceStart)
            if let file = length(clip.mediaID) { offset = min(offset, file - clip.duration - clip.sourceStart) }
        }
        guard offset != .zero else { return }
        for p in places {
            var clip = clipAt(p)
            clip.sourceStart = clip.sourceStart + offset
            setClip(clip, at: p)
        }
    }

    // MARK: Slide

    /// Moves a clip along its track, showing the same part of its file,
    /// while the clips touching it give way: the one before ends later or
    /// earlier and the one after starts so. Where nothing touches, the gap
    /// takes it, up to the next clip or zero. Linked clips slide together.
    public mutating func slide(_ id: UUID, by offset: Rational, least: Rational, alone: Bool = false,
                               length: (UUID) -> Rational?) {
        let places = group(id, alone: alone)
        guard !places.isEmpty else { return }
        var offset = offset
        var plan: [(ClipPlace, ClipPlace?, ClipPlace?)] = []
        for p in places {
            let clip = clipAt(p)
            let clips = tracks(p.kind)[p.track].clips
            let before = touchingBefore(p).flatMap { isLocked($0) ? nil : $0 }
            let after = touchingAfter(p).flatMap { isLocked($0) ? nil : $0 }
            if let before {
                let b = clipAt(before)
                offset = max(offset, least - b.duration)
                if let file = length(b.mediaID) { offset = min(offset, file - b.sourceStart - b.duration) }
            } else {
                let earliest = p.index > 0 ? clips[p.index - 1].end : .zero
                offset = max(offset, earliest - clip.start)
            }
            if let after {
                let a = clipAt(after)
                offset = min(offset, a.duration - least)
                offset = max(offset, Rational.zero - a.sourceStart)
            } else if p.index + 1 < clips.count {
                offset = min(offset, clips[p.index + 1].start - clip.end)
            }
            plan.append((p, before, after))
        }
        // The clips linked to the ones giving way move their edges with
        // them (a picture's sound), held by their own neighbours.
        let inPlan = Set(plan.flatMap { [$0.0, $0.1, $0.2].compactMap { $0.map { clipAt($0).id } } })
        let endFollowers = withLinked(Set(plan.compactMap { $0.1.map { clipAt($0).id } })).subtracting(inPlan)
            .compactMap { place(of: $0) }.filter { !isLocked($0) }
        let startFollowers = withLinked(Set(plan.compactMap { $0.2.map { clipAt($0).id } })).subtracting(inPlan)
            .compactMap { place(of: $0) }.filter { !isLocked($0) }
        for p in endFollowers {
            let clip = clipAt(p)
            let clips = tracks(p.kind)[p.track].clips
            offset = max(offset, least - clip.duration)
            if let file = length(clip.mediaID) { offset = min(offset, file - clip.sourceStart - clip.duration) }
            if p.index + 1 < clips.count { offset = min(offset, clips[p.index + 1].start - clip.end) }
        }
        for p in startFollowers {
            let clip = clipAt(p)
            let clips = tracks(p.kind)[p.track].clips
            offset = min(offset, clip.duration - least)
            offset = max(offset, Rational.zero - clip.sourceStart)
            offset = max(offset, (p.index > 0 ? clips[p.index - 1].end : .zero) - clip.start)
        }
        guard offset != .zero else { return }
        for p in endFollowers {
            var clip = clipAt(p)
            clip.duration = clip.duration + offset
            setClip(clip, at: p)
        }
        for p in startFollowers {
            var clip = clipAt(p)
            clip.start = clip.start + offset
            clip.sourceStart = clip.sourceStart + offset
            clip.duration = clip.duration - offset
            setClip(clip, at: p)
        }
        for (p, before, after) in plan {
            var clip = clipAt(p)
            clip.start = clip.start + offset
            setClip(clip, at: p)
            if let before {
                var b = clipAt(before)
                b.duration = b.duration + offset
                setClip(b, at: before)
            }
            if let after {
                var a = clipAt(after)
                a.start = a.start + offset
                a.sourceStart = a.sourceStart + offset
                a.duration = a.duration - offset
                setClip(a, at: after)
            }
        }
    }

    // MARK: Markers

    public mutating func addMarker(_ marker: Marker) {
        markers.append(marker)
        markers.sort { $0.time < $1.time }
    }

    public mutating func moveMarker(_ id: UUID, to time: Rational) {
        guard let i = markers.firstIndex(where: { $0.id == id }) else { return }
        markers[i].time = max(time, .zero)
        markers.sort { $0.time < $1.time }
    }

    public mutating func renameMarker(_ id: UUID, to name: String) {
        guard let i = markers.firstIndex(where: { $0.id == id }) else { return }
        markers[i].name = name
    }

    public mutating func removeMarkers(_ ids: Set<UUID>) {
        markers.removeAll { ids.contains($0.id) }
    }
}
