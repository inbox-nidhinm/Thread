import Foundation

/// A copy of a clip and the track it is on or bound for. A track that is
/// not there yet is added as the copy lands.
public struct ClipCopy: Sendable, Equatable {
    public var clip: Clip
    public var kind: TrackKind
    public var track: Int

    public init(clip: Clip, kind: TrackKind, track: Int) {
        self.clip = clip
        self.kind = kind
        self.track = track
    }
}

/// Duplicating clips (the user, 23 December 2026): Command-D puts the copy
/// right after the original, and Option-drag wherever it is dropped. The
/// copies are made once and then placed, so a drag's preview and what lands
/// are the same clips.
extension EditSequence {
    /// Copies of clips and of the clips linked to them, lying where the
    /// originals do. They are linked to each other as the originals are, and
    /// keep everything set on them. A transition on a cut comes along only
    /// when both clips it joins are copied; a fade at a lone edge always does.
    public func copies(of ids: Set<UUID>) -> [ClipCopy] {
        let copied = withLinked(ids)
        var links: [UUID: UUID] = [:]
        var made: [ClipCopy] = []
        for kind in [TrackKind.video, .audio] {
            for (t, track) in tracks(kind).enumerated() {
                let clips = track.clips
                for i in clips.indices where copied.contains(clips[i].id) {
                    var clip = clips[i]
                    clip.id = UUID()
                    if let old = clip.linkID {
                        let new = links[old] ?? UUID()
                        links[old] = new
                        clip.linkID = new
                    }
                    let before = i > 0 && clips[i - 1].end == clip.start ? clips[i - 1].id : nil
                    let after = i + 1 < clips.count && clips[i + 1].start == clip.end ? clips[i + 1].id : nil
                    clip.transitionIn = before.map(copied.contains) ?? true ? clip.transitionIn?.copy() : nil
                    clip.transitionOut = after.map(copied.contains) ?? true ? clip.transitionOut?.copy() : nil
                    made.append(ClipCopy(clip: clip, kind: kind, track: t))
                }
            }
        }
        return made
    }

    /// The copies placed right after their originals, as one run when there
    /// are several. Where a track has no room they go to the next one that
    /// does (up for picture, down for sound), and to a new one when none
    /// has. Nothing is ever overwritten.
    public func besideOriginals(_ copies: [ClipCopy]) -> [ClipCopy] {
        guard let start = copies.map(\.clip.start).min(), let end = copies.map(\.clip.end).max() else { return [] }
        let later = copies.map { $0.moved(by: end - start) }
        return [TrackKind.video, .audio].flatMap { kind in withRoom(later.filter { $0.kind == kind }) }
    }

    /// The copies as a drag drops them: `offset` later and, for the kind of
    /// clip grabbed, `shift` tracks up (picture) or down (sound), held at
    /// zero and to the tracks there are, as a move is. They overwrite what
    /// they land on, also as a move does, but for clips of the other kind
    /// when the grabbed ones change track: those find room, so a picture
    /// copied straight up never writes its sound over the original's.
    /// Empty where nothing would land: on the originals, or a locked track.
    public func dropped(_ copies: [ClipCopy], by offset: Rational, _ grabbed: TrackKind, tracks shift: Int) -> [ClipCopy] {
        guard let earliest = copies.map(\.clip.start).min() else { return [] }
        let offset = max(offset, Rational.zero - earliest)
        let rows = copies.filter { $0.kind == grabbed }.map(\.track)
        let count = tracks(grabbed).count
        let shift = min(max(shift, -(rows.min() ?? 0)), count - 1 - (rows.max() ?? 0))
        guard offset != .zero || shift != 0 else { return [] }
        let later = copies.map { $0.moved(by: offset) }
        var held = later.filter { $0.kind == grabbed }
        for i in held.indices { held[i].track += shift }
        guard !held.contains(where: { tracks(grabbed)[$0.track].isLocked }) else { return [] }
        let others = later.filter { $0.kind != grabbed }
        let stay = shift == 0 && !others.contains { tracks($0.kind)[$0.track].isLocked }
        return held + (stay ? others : withRoom(others))
    }

    /// Copies of one kind on the first tracks where all of them fit, going
    /// out from the ones they are on and keeping their order. A track not
    /// there yet has room.
    private func withRoom(_ copies: [ClipCopy]) -> [ClipCopy] {
        var copies = copies
        while copies.contains(where: { !hasRoom(for: $0) }) {
            for i in copies.indices { copies[i].track += 1 }
        }
        return copies
    }

    private func hasRoom(for copy: ClipCopy) -> Bool {
        let tracks = tracks(copy.kind)
        guard tracks.indices.contains(copy.track) else { return true }
        return !tracks[copy.track].isLocked && isFree(copy.kind, track: copy.track, from: copy.clip.start, to: copy.clip.end)
    }

    /// Puts the copies in, adding the tracks they need.
    public mutating func add(_ copies: [ClipCopy]) {
        for copy in copies {
            ensureTracks(copy.kind, count: copy.track + 1)
            put(copy.clip, copy.kind, track: copy.track)
        }
    }
}

extension ClipCopy {
    fileprivate func moved(by offset: Rational) -> ClipCopy {
        var copy = self
        copy.clip.start = clip.start + offset
        return copy
    }
}

extension Transition {
    /// The same transition as one of its own.
    fileprivate func copy() -> Transition {
        Transition(kind: kind, duration: duration, colour: colour, direction: direction)
    }
}
