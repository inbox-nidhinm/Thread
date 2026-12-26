import Foundation
import ThreadModel

/// A project as the tools show it: what an AI needs to edit it and no more,
/// since every word of it is read. Whatever is at its usual value is left out.
struct Outline {
    let project: Project
    let ids: ShortIDs
    let missing: Set<UUID>
    private var sequence: EditSequence { project.sequences[0] }

    /// The most clips given at once.
    static let mostClips = 400

    init(_ project: Project, missing: Set<UUID> = []) {
        self.project = project
        self.missing = missing
        ids = ShortIDs(project)
    }

    private typealias Member = JSONValue.Member

    /// To a ten-thousandth: finer than any frame, so it reads back as the
    /// frame it was.
    static func seconds(_ time: Rational) -> JSONValue { number(time.seconds) }
    private static func number(_ n: Double) -> JSONValue { .number((n * 10_000).rounded() / 10_000) }

    // MARK: Whole

    func whole(name: String, from: Rational?, to: Rational?, tracks wanted: Set<String>, media: Bool) throws -> JSONValue {
        let format = sequence.format
        var settings: [Member] = [.init("width", .number(Double(format.width))), .init("height", .number(Double(format.height))),
                                  .init("fps", .number(Double(format.frameRate.description) ?? format.frameRate.perSecond.seconds)),
                                  .init("duration", Self.seconds(sequence.duration))]
        if format.dynamicRange.isHDR { settings.append(.init("dynamic_range", .string(format.dynamicRange.rawValue))) }
        if sequence.softFade > .zero { settings.append(.init("soft_fade", Self.seconds(sequence.softFade))) }
        var members: [Member] = [.init("project", .string(name)), .init("sequence", .object(settings))]
        if media { members.append(.init("media", mediaList())) }

        let links = links
        var room = Self.mostClips, left = 0, resume: Rational?
        var tracks: [JSONValue] = []
        let rows = sequence.videoTracks.indices.reversed().map { (TrackKind.video, $0) } + sequence.audioTracks.indices.map { (.audio, $0) }
        for (kind, index) in rows {
            let track = sequence.tracks(kind)[index], label = Arguments.name(kind, index)
            guard wanted.isEmpty || wanted.contains(label) else { continue }
            var row: [Member] = [.init("track", .string(label))]
            for (on, what) in [(track.isMuted, "muted"), (track.isSolo, "solo"), (track.isHidden, "hidden"), (track.isLocked, "locked")] where on {
                row.append(.init(what, true))
            }
            let inside = track.clips.filter { clip in (from.map { clip.end > $0 } ?? true) && (to.map { clip.start < $0 } ?? true) }
            let shown = inside.prefix(room)
            room -= shown.count
            if shown.count < inside.count {
                left += inside.count - shown.count
                let next = inside[shown.count].start
                resume = resume.map { min($0, next) } ?? next
            }
            row.append(.init("clips", .array(shown.map { self.clip($0, links: links) })))
            tracks.append(.object(row))
        }
        members.append(.init("tracks", .array(tracks)))
        if left > 0, let resume {
            members.append(.init("left_out", .string("\(left) more clips. Ask again with from \(Self.seconds(resume).text), or for fewer tracks.")))
        }
        if !sequence.markers.isEmpty { members.append(.init("markers", markers(sequence.markers))) }
        let comments = sequence.commentsNewestFirst.filter { comment in (from.map { comment.time >= $0 || comment.end > $0 } ?? true) && (to.map { comment.time < $0 } ?? true) }
        if !comments.isEmpty { members.append(.init("comments", self.comments(comments))) }
        return .object(members)
    }

    /// Comments, each with where it points in a clip's own measure, so what
    /// it asks for can be put there, and the box round what was drawn.
    func comments(_ comments: [Comment]) -> JSONValue {
        let width = Double(sequence.format.width), height = Double(sequence.format.height)
        func pixels(_ share: Double, _ size: Double) -> JSONValue { .number(((share - 0.5) * size).rounded()) }
        return .array(comments.map { comment in
            var m: [Member] = [.init("id", ids.short(comment.id)), .init("time", Self.seconds(comment.time)), .init("text", .string(comment.text)),
                               .init("x", pixels(comment.point.x, width)), .init("y", pixels(comment.point.y, height))]
            if comment.hasLength { m.insert(.init("end", Self.seconds(comment.end)), at: 2) }
            let xs = comment.stroke.map(\.x), ys = comment.stroke.map(\.y)
            if let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() {
                m.append(.init("drawn", ["left": pixels(left, width), "top": pixels(top, height), "right": pixels(right, width), "bottom": pixels(bottom, height)]))
            }
            if comment.isResolved { m.append(.init("resolved", true)) }
            return .object(m)
        })
    }

    func markers(_ markers: [Marker]) -> JSONValue {
        .array(markers.map { ["id": ids.short($0.id), "time": Self.seconds($0.time), "name": .string($0.name)] })
    }

    // MARK: Media

    func mediaList(_ only: Set<UUID>? = nil) -> JSONValue {
        .array(project.media.filter { only?.contains($0.id) ?? true }.map(asset))
    }

    private func asset(_ asset: MediaAsset) -> JSONValue {
        var m: [Member] = [.init("id", ids.short(asset.id)), .init("name", .string(asset.name)), .init("kind", .string(asset.kind.rawValue))]
        if let d = asset.info.duration { m.append(.init("duration", Self.seconds(d))) }
        if let w = asset.info.pixelWidth, let h = asset.info.pixelHeight { m.append(.init("size", .string("\(w)x\(h)"))) }
        if let rate = asset.info.frameRate { m.append(.init("fps", .number(Double(rate.description) ?? rate.perSecond.seconds))) }
        if asset.kind == .video, !asset.info.hasSound { m.append(.init("sound", false)) }
        if let range = asset.info.colour?.dynamicRange, range.isHDR { m.append(.init("hdr", true)) }
        if missing.contains(asset.id) { m.append(.init("missing", true)) }
        return .object(m)
    }

    // MARK: Clips

    /// Clips linked to each other, by their link.
    private var links: [UUID: [UUID]] {
        var found: [UUID: [UUID]] = [:]
        for clip in sequence.allClips { if let link = clip.linkID { found[link, default: []].append(clip.id) } }
        return found
    }

    /// The clips asked for, each with the track it is on, in time order.
    func clips(_ wanted: Set<UUID>) -> JSONValue {
        guard !wanted.isEmpty else { return [] }
        let links = links
        var found: [(Rational, JSONValue)] = []
        for kind in [TrackKind.video, .audio] {
            for (t, track) in sequence.tracks(kind).enumerated() {
                for clip in track.clips where wanted.contains(clip.id) {
                    found.append((clip.start, self.clip(clip, links: links, track: Arguments.name(kind, t))))
                }
            }
        }
        return .array(found.sorted { $0.0 < $1.0 }.prefix(Self.mostClips).map(\.1))
    }

    private func clip(_ clip: Clip, links: [UUID: [UUID]], track: String? = nil) -> JSONValue {
        var m: [Member] = [.init("id", ids.short(clip.id))]
        if let track { m.append(.init("track", .string(track))) }
        // A text has words in place of a file.
        if let text = clip.text {
            m.append(.init("text", ["words": .string(text.words), "font": .string(text.fontFamily), "weight": .number(Double(text.fontWeight)),
                                    "size": Self.number(text.fontSize), "align": .string(text.alignment.rawValue), "colour": .string(text.colour)]))
        } else {
            m.append(.init("media", ids.short(clip.mediaID)))
        }
        m += [.init("start", Self.seconds(clip.start)), .init("end", Self.seconds(clip.end))]
        if clip.text == nil { m.append(.init("in", Self.seconds(clip.sourceStart))) }
        let others = clip.linkID.flatMap { links[$0] }?.filter { $0 != clip.id } ?? []
        if !others.isEmpty { m.append(.init("linked", .array(others.map(ids.short)))) }
        if clip.isFreeze { m.append(.init("freeze", true)) } else if clip.speed != Rational(1) { m.append(.init("speed", Self.number(clip.speed.seconds))) }
        if clip.isReversed { m.append(.init("reversed", true)) }
        if clip.volume != 1 { m.append(.init("volume", Self.number(clip.volume))) }
        let t = clip.transform, usual = ClipTransform()
        for (key, value, other) in [("x", t.x, usual.x), ("y", t.y, usual.y), ("scale", t.scale, usual.scale), ("rotation", t.rotation, usual.rotation),
                                    ("opacity", t.opacity, usual.opacity), ("crop_left", t.cropLeft, 0), ("crop_top", t.cropTop, 0),
                                    ("crop_right", t.cropRight, 0), ("crop_bottom", t.cropBottom, 0)] where value != other {
            m.append(.init(key, Self.number(value)))
        }
        if t.isFlippedHorizontally { m.append(.init("flip_h", true)) }
        if t.isFlippedVertically { m.append(.init("flip_v", true)) }
        if let transition = clip.transitionIn { m.append(.init("transition_in", self.transition(transition))) }
        if let transition = clip.transitionOut { m.append(.init("transition_out", self.transition(transition))) }
        return .object(m)
    }

    private func transition(_ t: Transition) -> JSONValue {
        var m: [Member] = [.init("id", ids.short(t.id)), .init("kind", .string(t.kind.rawValue)), .init("duration", Self.seconds(t.duration))]
        if t.kind == .dipToColour { m.append(.init("colour", .string(t.colour))) }
        if t.kind == .wipe { m.append(.init("direction", .string(t.direction.rawValue))) }
        return .object(m)
    }
}
