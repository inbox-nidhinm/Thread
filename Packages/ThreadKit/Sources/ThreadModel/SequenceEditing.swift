import Foundation

/// Video or audio: which list of tracks a clip is on.
public enum TrackKind: String, Codable, Sendable, Hashable {
    case video, audio
}

/// Where a clip is: its kind of track, the track's place and the clip's.
public struct ClipPlace: Hashable, Sendable {
    public var kind: TrackKind
    public var track: Int
    public var index: Int
}

/// Which end of a clip a trim moves.
public enum ClipEdge: String, Sendable {
    case start, end
}

/// The rules of the timeline, as changes to a sequence. Every one keeps the
/// sequence whole: clips on a track in time order, never overlapping, never
/// before zero, and never reaching past their file.
///
/// Linked clips (a video's picture and its sound, `Clip.linkID`) move, trim,
/// split and go together; detaching clears the link.
extension EditSequence {
    // MARK: Finding

    public func tracks(_ kind: TrackKind) -> [Track] { kind == .video ? videoTracks : audioTracks }

    public mutating func withTracks<T>(_ kind: TrackKind, _ change: (inout [Track]) -> T) -> T {
        kind == .video ? change(&videoTracks) : change(&audioTracks)
    }

    public var allClips: [Clip] { (videoTracks + audioTracks).flatMap(\.clips) }

    /// Changes the clips with these ids where they are.
    public mutating func updateClips(_ ids: Set<UUID>, _ change: (inout Clip) -> Void) {
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices {
                    for c in tracks[t].clips.indices where ids.contains(tracks[t].clips[c].id) { change(&tracks[t].clips[c]) }
                }
            }
        }
    }

    public func place(of id: UUID) -> ClipPlace? {
        for kind in [TrackKind.video, .audio] {
            for (t, track) in tracks(kind).enumerated() {
                if let i = track.clips.firstIndex(where: { $0.id == id }) { return ClipPlace(kind: kind, track: t, index: i) }
            }
        }
        return nil
    }

    public func clip(_ id: UUID) -> Clip? {
        place(of: id).map { tracks($0.kind)[$0.track].clips[$0.index] }
    }

    /// The clips with these ids, in one walk: `clip(_:)` for each of many
    /// searches the whole sequence every time.
    public func clips(_ ids: Set<UUID>) -> [Clip] { clips(ids, .video) + clips(ids, .audio) }

    /// Those of them on tracks of one kind.
    public func clips(_ ids: Set<UUID>, _ kind: TrackKind) -> [Clip] {
        guard !ids.isEmpty else { return [] }
        var found: [Clip] = []
        for track in tracks(kind) {
            for i in track.clips.indices where ids.contains(track.clips[i].id) { found.append(track.clips[i]) }
        }
        return found
    }

    /// The ids given and every clip linked to any of them.
    public func withLinked(_ ids: Set<UUID>) -> Set<UUID> {
        // Two walks of the clips, however many are asked for: looking each
        // up on its own took seconds with every clip of a long one selected.
        // Read where they are, as copying a clip out costs more than this.
        var links = Set<UUID>()
        for tracks in [videoTracks, audioTracks] {
            for track in tracks {
                for i in track.clips.indices {
                    if let link = track.clips[i].linkID, ids.contains(track.clips[i].id) { links.insert(link) }
                }
            }
        }
        guard !links.isEmpty else { return ids }
        var all = ids
        for tracks in [videoTracks, audioTracks] {
            for track in tracks {
                for i in track.clips.indices {
                    if let link = track.clips[i].linkID, links.contains(link) { all.insert(track.clips[i].id) }
                }
            }
        }
        return all
    }

    /// Where the last clip ends. A track's clips are in time order and never overlap, so its last one
    /// ends last. The ruler asks for every mark it draws.
    public var duration: Rational { max(Self.end(of: videoTracks), Self.end(of: audioTracks)) }

    private static func end(of tracks: [Track]) -> Rational {
        tracks.reduce(.zero) { max($0, $1.clips.last?.end ?? .zero) }
    }

    public var isEmpty: Bool { videoTracks.allSatisfy(\.clips.isEmpty) && audioTracks.allSatisfy(\.clips.isEmpty) }

    /// Whether any clip on a track of `kind` at `track` lies in `start..<end`,
    /// leaving out the clips in `except`.
    public func isFree(_ kind: TrackKind, track: Int, from start: Rational, to end: Rational, except: Set<UUID> = []) -> Bool {
        guard tracks(kind).indices.contains(track) else { return false }
        return !tracks(kind)[track].clips.contains { !except.contains($0.id) && $0.start < end && start < $0.end }
    }

    // MARK: Placing

    /// Clears `start..<end` on a track, as an overwrite does: clips wholly
    /// inside go, clips across an edge are cut back to it, and a clip across
    /// both is cut in two.
    public mutating func clear(_ kind: TrackKind, track: Int, from start: Rational, to end: Rational) {
        guard start < end else { return }
        withTracks(kind) { tracks in
            guard tracks.indices.contains(track) else { return }
            var kept: [Clip] = []
            for clip in tracks[track].clips {
                if clip.end <= start || clip.start >= end {
                    kept.append(clip)
                    continue
                }
                if clip.start < start {
                    kept.append(clip.cut(at: start).0)
                }
                if clip.end > end {
                    // The second half of a clip cut in two is a clip of its
                    // own, no longer linked; a clip cut only at its head
                    // stays itself.
                    if clip.start < start {
                        kept.append(clip.cut(at: end).1)
                    } else {
                        var right = clip
                        right.trimStart(end - clip.start)
                        right.transitionIn = nil
                        kept.append(right)
                    }
                }
            }
            tracks[track].clips = kept.sorted { $0.start < $1.start }
        }
    }

    /// Puts a clip on a track, overwriting what was there.
    public mutating func put(_ clip: Clip, _ kind: TrackKind, track: Int) {
        guard tracks(kind).indices.contains(track) else { return }
        clear(kind, track: track, from: clip.start, to: clip.end)
        withTracks(kind) { tracks in
            tracks[track].clips.append(clip)
            tracks[track].clips.sort { $0.start < $1.start }
        }
    }

    /// Adds tracks of `kind` until there are at least `count`.
    public mutating func ensureTracks(_ kind: TrackKind, count: Int) {
        withTracks(kind) { tracks in
            while tracks.count < count {
                tracks.append(Track(name: Self.trackName(kind, tracks.count)))
            }
        }
    }

    // MARK: Removing

    /// Takes clips out, leaving gaps (a lift). Linked clips go too.
    public mutating func remove(_ ids: Set<UUID>) {
        let all = withLinked(ids)
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices where !tracks[t].isLocked { tracks[t].clips.removeAll { all.contains($0.id) } }
            }
        }
    }

    // MARK: Moving

    /// Moves clips (and those linked to them) by `offset` in time, and
    /// video clips up by `videoTracks` and audio clips down by `audioTracks`
    /// tracks. The move is held so nothing starts before zero and no clip
    /// lands off the tracks (or, `addingTracks`, those it needs are added);
    /// what it lands on is overwritten. Clips on a locked track stay where
    /// they are, and clips that would land on one keep to their own tracks.
    public mutating func move(_ ids: Set<UUID>, by offset: Rational, videoTracks videoShift: Int = 0, audioTracks audioShift: Int = 0,
                              addingTracks: Bool = false) {
        let moving = withLinked(ids).compactMap { id in place(of: id).map { (id, $0) } }
            .filter { !tracks($0.1.kind)[$0.1.track].isLocked }
        guard !moving.isEmpty else { return }
        // Held at zero.
        let earliest = moving.map { tracks($0.1.kind)[$0.1.track].clips[$0.1.index].start }.min() ?? .zero
        let offset = max(offset, Rational.zero - earliest)
        // Held to the tracks there are.
        func held(_ kind: TrackKind, _ shift: Int) -> Int {
            let rows = moving.filter { $0.1.kind == kind }.map(\.1.track)
            guard let low = rows.min(), let high = rows.max() else { return 0 }
            if addingTracks { ensureTracks(kind, count: high + shift + 1) }
            let shift = min(max(shift, -low), tracks(kind).count - 1 - high)
            return rows.contains { tracks(kind)[$0 + shift].isLocked } ? 0 : shift
        }
        let shifts: [TrackKind: Int] = [.video: held(.video, videoShift), .audio: held(.audio, audioShift)]
        var lifted: [(Clip, TrackKind, Int)] = []
        for (_, place) in moving {
            var clip = tracks(place.kind)[place.track].clips[place.index]
            clip.start = clip.start + offset
            lifted.append((clip, place.kind, place.track + (shifts[place.kind] ?? 0)))
        }
        let movingIDs = Set(moving.map(\.0))
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices { tracks[t].clips.removeAll { movingIDs.contains($0.id) } }
            }
        }
        for (clip, kind, track) in lifted { put(clip, kind, track: track) }
    }

    // MARK: Trimming

    /// Moves one end of a clip, and the same end of the clips linked to it
    /// (unless `alone`: a J or L cut), by `offset`. Held so the clip keeps at
    /// least `least` of length, does not reach before its file's start or
    /// past its end (`length`), before zero, or over its neighbours.
    public mutating func trim(_ id: UUID, _ edge: ClipEdge, by offset: Rational, least: Rational, alone: Bool = false,
                              length: (UUID) -> Rational?) {
        let ids = (alone ? [id] : withLinked([id])).filter { place(of: $0).map { !tracks($0.kind)[$0.track].isLocked } ?? false }
        guard !ids.isEmpty else { return }
        var offset = offset
        // Hold the offset to what every clip involved allows.
        for clipID in ids {
            guard let p = place(of: clipID) else { continue }
            let track = tracks(p.kind)[p.track]
            let clip = track.clips[p.index]
            let before = p.index > 0 ? track.clips[p.index - 1].end : .zero
            let after = p.index + 1 < track.clips.count ? track.clips[p.index + 1].start : nil
            switch edge {
            case .start:
                // Earliest: the file's start, zero, the clip before.
                var low = before - clip.start
                if let room = clip.headRoom(file: length(clip.mediaID)) { low = max(low, Rational.zero - room) }
                let high = clip.duration - least
                offset = min(max(offset, low), high)
            case .end:
                // No stand-in for "no limit": a huge number overflows when
                // compared with a time over 90,000ths of a second.
                offset = max(offset, least - clip.duration)
                if let room = clip.tailRoom(file: length(clip.mediaID)) { offset = min(offset, room) }
                if let after { offset = min(offset, after - clip.end) }
            }
        }
        for clipID in ids {
            guard let p = place(of: clipID) else { continue }
            withTracks(p.kind) { tracks in
                var clip = tracks[p.track].clips[p.index]
                switch edge {
                case .start:
                    clip.trimStart(offset)
                case .end:
                    clip.trimEnd(offset)
                }
                tracks[p.track].clips[p.index] = clip
            }
        }
    }

    // MARK: Splitting

    /// Cuts the clips in `ids` (and those linked to them) in two at `time`,
    /// as the blade does. The second halves are linked to each other as the
    /// first halves were. Returns the second halves' ids.
    @discardableResult
    public mutating func split(_ ids: Set<UUID>, at time: Rational) -> Set<UUID> {
        let cut = withLinked(ids)
        var newLinks: [UUID: UUID] = [:]
        var made = Set<UUID>()
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices where !tracks[t].isLocked {
                    var clips: [Clip] = []
                    for clip in tracks[t].clips {
                        guard cut.contains(clip.id), clip.start < time, time < clip.end else {
                            clips.append(clip)
                            continue
                        }
                        let (left, cutOff) = clip.cut(at: time)
                        var right = cutOff
                        let link = clip.linkID.map { old in
                            if let new = newLinks[old] { return new }
                            let new = UUID()
                            newLinks[old] = new
                            return new
                        }
                        right.linkID = link
                        made.insert(right.id)
                        clips.append(left)
                        clips.append(right)
                    }
                    tracks[t].clips = clips
                }
            }
        }
        return made
    }

    /// Every clip under `time` on tracks that are not locked.
    public func clips(at time: Rational) -> Set<UUID> {
        Set(allClips.filter { $0.start < time && time < $0.end }.map(\.id))
    }

    // MARK: Linking

    /// Parts clips from the ones linked to them: the picture and its sound
    /// then move on their own.
    public mutating func detach(_ ids: Set<UUID>) {
        let all = withLinked(ids)
        setLink(of: all, to: nil)
    }

    /// Links clips so they move together.
    public mutating func link(_ ids: Set<UUID>) {
        guard ids.count > 1 else { return }
        setLink(of: withLinked(ids), to: UUID())
    }

    private mutating func setLink(of ids: Set<UUID>, to link: UUID?) {
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices {
                    for c in tracks[t].clips.indices where ids.contains(tracks[t].clips[c].id) {
                        tracks[t].clips[c].linkID = link
                    }
                }
            }
        }
    }

    /// Whether any of `ids` is linked to another clip.
    public func hasLinks(_ ids: Set<UUID>) -> Bool {
        let links = Set(clips(ids).compactMap(\.linkID))
        guard !links.isEmpty else { return false }
        var seen = Set<UUID>()
        for tracks in [videoTracks, audioTracks] {
            for track in tracks {
                for i in track.clips.indices {
                    if let link = track.clips[i].linkID, links.contains(link), !seen.insert(link).inserted { return true }
                }
            }
        }
        return false
    }
}
