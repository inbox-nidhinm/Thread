import Foundation

/// A change of picture at a cut, or a fade at a clip's lone edge: Final Cut
/// Pro's way, the transition is centred on the cut and keeps the length
/// asked for; a clip with no footage past its end holds its last frame
/// during it, and one with none before its start holds its first (the
/// user, 22 December 2026).
public struct Transition: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case crossDissolve, dipToColour, wipe

        public var title: String {
            switch self {
            case .crossDissolve: "Cross Dissolve"
            case .dipToColour: "Dip to Colour"
            case .wipe: "Wipe"
            }
        }
    }

    /// Where a wipe goes: `left` wipes from right to left.
    public enum Direction: String, Codable, Sendable, CaseIterable {
        case left, right, up, down
    }

    public let id: UUID
    public var kind: Kind
    public var duration: Rational
    /// The colour a Dip to Colour passes through, as "#RRGGBB".
    public var colour: String
    public var direction: Direction

    public static let standardLength = Rational(1)

    public init(id: UUID = UUID(), kind: Kind = .crossDissolve, duration: Rational = Transition.standardLength,
                colour: String = "#000000", direction: Direction = .left) {
        self.id = id
        self.kind = kind
        self.duration = duration
        self.colour = colour
        self.direction = direction
    }

    /// The colour as red, green and blue from 0 to 1.
    public var rgb: (Double, Double, Double) {
        let hex = colour.hasPrefix("#") ? String(colour.dropFirst()) : colour
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return (0, 0, 0) }
        return (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }
}

/// A transition where it falls in the sequence: its stretch of time (held
/// inside the clips it joins), and the clips going out and coming in (nil
/// for a fade from or to nothing).
public struct PlacedTransition: Sendable, Equatable {
    public var transition: Transition
    public var range: Range<Rational>
    public var outgoing: Clip?
    public var incoming: Clip?
    /// The clip holding it, and whether it is that clip's `transitionIn`.
    public var owner: UUID
    public var isIn: Bool

    /// How far through, from 0 to 1, at `time`.
    public func progress(at time: Rational) -> Double {
        let length = (range.upperBound - range.lowerBound).seconds
        return length > 0 ? min(max((time - range.lowerBound).seconds / length, 0), 1) : 1
    }
}

extension Track {
    /// Every transition on the track, in time order. A cut's transition is
    /// centred on it, half on each side, each half no longer than the clip
    /// it lies over; a lone edge's lies inside its clip.
    public var placedTransitions: [PlacedTransition] {
        var found: [PlacedTransition] = []
        for (i, clip) in clips.enumerated() {
            let before = i > 0 && clips[i - 1].end == clip.start ? clips[i - 1] : nil
            let after = i + 1 < clips.count && clips[i + 1].start == clip.end ? clips[i + 1] : nil
            if let t = clip.transitionIn {
                if let before {
                    let half = min(t.duration / Rational(2), before.duration, clip.duration)
                    found.append(PlacedTransition(transition: t, range: clip.start - half..<clip.start + half,
                                                  outgoing: before, incoming: clip, owner: clip.id, isIn: true))
                } else {
                    found.append(PlacedTransition(transition: t, range: clip.start..<clip.start + min(t.duration, clip.duration),
                                                  outgoing: nil, incoming: clip, owner: clip.id, isIn: true))
                }
            }
            // A transition at an end with a clip after it gives way to that
            // clip's own, and otherwise stands for the cut.
            if let t = clip.transitionOut {
                if let after {
                    guard after.transitionIn == nil else { continue }
                    let half = min(t.duration / Rational(2), clip.duration, after.duration)
                    found.append(PlacedTransition(transition: t, range: clip.end - half..<clip.end + half,
                                                  outgoing: clip, incoming: after, owner: clip.id, isIn: false))
                } else {
                    found.append(PlacedTransition(transition: t, range: clip.end - min(t.duration, clip.duration)..<clip.end,
                                                  outgoing: clip, incoming: nil, owner: clip.id, isIn: false))
                }
            }
        }
        return found.filter { $0.range.lowerBound < $0.range.upperBound }.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }
}

extension EditSequence {
    /// The transition with this id, where it falls.
    public func placedTransition(_ id: UUID) -> PlacedTransition? {
        videoTracks.lazy.flatMap(\.placedTransitions).first { $0.transition.id == id }
    }

    /// What `new` becomes dropped on a picture clip at `time`, and the edge
    /// it goes to: the nearer one. Where that edge or its cut has a
    /// transition already, that one changes its kind and keeps the rest.
    /// Nil on a locked track.
    public func droppedTransition(_ new: Transition, on id: UUID, at time: Rational) -> (transition: Transition, edge: ClipEdge)? {
        guard let p = place(of: id), p.kind == .video, !videoTracks[p.track].isLocked else { return nil }
        let clip = videoTracks[p.track].clips[p.index]
        let edge: ClipEdge = time - clip.start < clip.end - time ? .start : .end
        let there = videoTracks[p.track].placedTransitions.first { (edge == .start ? $0.incoming : $0.outgoing)?.id == id }
        guard var changed = there?.transition else { return (new, edge) }
        changed.kind = new.kind
        return (changed, edge)
    }

    /// Puts `transition` at an edge of a clip: at its start, or at its end.
    /// An end touching a clip after it puts it at that clip's start, as the
    /// cut's. One already there is replaced.
    public mutating func addTransition(_ transition: Transition, at id: UUID, _ edge: ClipEdge) {
        guard let p = place(of: id), !tracks(p.kind)[p.track].isLocked else { return }
        withTracks(p.kind) { tracks in
            var clips = tracks[p.track].clips
            switch edge {
            case .start:
                clips[p.index].transitionIn = transition
                if p.index > 0, clips[p.index - 1].end == clips[p.index].start { clips[p.index - 1].transitionOut = nil }
            case .end:
                if p.index + 1 < clips.count, clips[p.index + 1].start == clips[p.index].end {
                    clips[p.index + 1].transitionIn = transition
                    clips[p.index].transitionOut = nil
                } else {
                    clips[p.index].transitionOut = transition
                }
            }
            tracks[p.track].clips = clips
        }
    }

    /// Changes a transition in place (its kind, length, colour, direction).
    public mutating func updateTransition(_ transition: Transition) {
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices where !tracks[t].isLocked {
                    for c in tracks[t].clips.indices {
                        if tracks[t].clips[c].transitionIn?.id == transition.id { tracks[t].clips[c].transitionIn = transition }
                        if tracks[t].clips[c].transitionOut?.id == transition.id { tracks[t].clips[c].transitionOut = transition }
                    }
                }
            }
        }
    }

    public mutating func removeTransitions(_ ids: Set<UUID>) {
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                for t in tracks.indices where !tracks[t].isLocked {
                    for c in tracks[t].clips.indices {
                        if let id = tracks[t].clips[c].transitionIn?.id, ids.contains(id) { tracks[t].clips[c].transitionIn = nil }
                        if let id = tracks[t].clips[c].transitionOut?.id, ids.contains(id) { tracks[t].clips[c].transitionOut = nil }
                    }
                }
            }
        }
    }
}
