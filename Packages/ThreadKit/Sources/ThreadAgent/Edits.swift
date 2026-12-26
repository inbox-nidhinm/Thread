import Foundation
import ThreadEditing
import ThreadModel

/// The tools that change the project. Each call is worked out on a copy, its
/// items one after another, and becomes one undo step; anything refused on
/// the way leaves the project as it was.
extension ThreadAgent {
    func edit(_ name: String, _ a: Arguments, _ editor: any AgentEditor) throws -> JSONValue {
        let store = editor.store
        switch name {
        case "add_clips": return try store.perform(named: "Add Clips") { try addClips(a, &$0) }
        case "update_clips": return try store.perform(named: "Change Clips") { try updateClips(a, &$0) }
        case "split": return try store.perform(named: "Split") { try split(a, &$0) }
        case "remove_ranges": return try store.perform(named: "Ripple Delete") { try removeRanges(a, &$0) }
        case "delete": return try store.perform(named: "Delete") { try delete(a, &$0) }
        case "arrange": return try store.perform(named: Self.title(ofArranging: a)) { try arrange(a, &$0) }
        case "set_transitions": return try store.perform(named: "Change Transitions") { try setTransitions(a, &$0) }
        case "set_markers": return try store.perform(named: "Change Markers") { try setMarkers(a, &$0) }
        case "set_comments": return try store.perform(named: Self.title(ofComments: a)) { try setComments(a, at: editor.playhead, &$0) }
        case "set_tracks": return try store.perform(named: "Change Tracks") { try setTracks(a, &$0) }
        case "set_sequence": return try store.perform(named: "Sequence Settings") { try setSequence(a, &$0) }
        default: throw AgentError("There is no tool called \(name)")
        }
    }

    /// The clips a call changed, and how long the sequence is now.
    private func changed(_ clips: Set<UUID>, _ steps: ProjectStore.Steps) -> JSONValue {
        ["clips": Outline(steps.project).clips(clips), "duration": Outline.seconds(steps.project.sequences[0].duration)]
    }

    // MARK: Adding

    private enum Mode: String, CaseIterable { case append, overwrite, insert }
    private enum Only: String, CaseIterable { case video, audio }

    private func addClips(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let mode = try a.choice("mode", Mode.self) ?? .append, items = try a.objects("clips")
        guard !items.isEmpty else { throw AgentError("clips is needed") }
        let find = Finder(steps.project)
        let id = steps.project.sequences[0].id
        var made = Set<UUID>(), next: Rational?
        for item in items {
            let asset = try find.asset(item.needed("media_id")), only = try item.choice("only", Only.self)
            var sequence = steps.project.sequences[0]
            // As the first video placed by hand does.
            if sequence.awaitsFootage, asset.kind == .video {
                let format = Placement.format(from: asset, keeping: sequence.format)
                if format != sequence.format { steps.apply(.sequence(id, .setFormat(format))) }
                sequence = steps.project.sequences[0]
            }
            let rate = sequence.format.frameRate, frame = rate.frameDuration
            let video = try item.track("track"), audio = try item.track("audio_track")
            guard video?.kind != .audio || asset.kind == .audio, audio?.kind != .video else { throw AgentError("track is a video track, audio_track an audio one") }
            let audioTrack = audio?.index ?? (video?.kind == .audio ? video!.index : 0)
            guard let at = mode == .append ? sequence.duration : try item.time("at", rate) ?? next else {
                throw AgentError("at is needed, in seconds, on the first clip")
            }
            guard at >= .zero else { throw AgentError("at cannot be before 0") }

            var placed = Placement.clips(for: asset, at: at, videoTrack: video?.kind == .video ? video!.index : 0, audioTrack: audioTrack, rate: rate)
            if let only { placed.removeAll { $0.kind.rawValue != only.rawValue } }
            guard !placed.isEmpty else { throw AgentError("\(asset.name) has nothing to place\(only.map { " as \($0.rawValue)" } ?? "")") }
            // The stretch of the file wanted.
            let whole = placed[0].clip.duration, from = try item.time("in", rate) ?? .zero
            var length = whole - from
            if asset.kind == .image {
                length = try item.time("duration", rate) ?? whole
            } else if let out = try item.time("out", rate) {
                length = min(out, whole) - from
            } else if let asked = try item.time("duration", rate) {
                length = min(asked, length)
            }
            guard from >= .zero, length >= frame else { throw AgentError("in and out must be a stretch of \(asset.name), which is \(Outline.seconds(whole).text) seconds long") }
            for i in placed.indices {
                if asset.kind != .image { placed[i].clip.sourceStart = from }
                placed[i].clip.duration = length
                if placed.count == 1 { placed[i].clip.linkID = nil }
                try Finder(steps.project).free(placed[i].kind, placed[i].track)
            }
            steps.apply(.sequence(id, mode == .insert ? .insert(placed) : .place(placed)))
            made.formUnion(placed.map(\.clip.id))
            next = at + length
        }
        return changed(made, steps)
    }

    // MARK: Changing

    private func updateClips(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let items = try a.objects("clips")
        guard !items.isEmpty else { throw AgentError("clips is needed") }
        let find = Finder(steps.project), id = find.sequence.id, rate = find.sequence.format.frameRate
        var touched = Set<UUID>()
        for item in items {
            let text = try item.needed("id"), (first, place) = try find.freeClip(text)
            func now(_ steps: ProjectStore.Steps) throws -> Clip {
                guard let clip = steps.project.sequences[0].clip(first.id) else { throw AgentError("Clip \(text) was covered by another change in the same call") }
                return clip
            }
            let ripple = try item.bool("ripple") ?? false, alone = try item.bool("alone") ?? false
            touched.formUnion(alone ? [first.id] : find.sequence.withLinked([first.id]))

            // Its length first, then where it goes, then how it looks.
            if let speed = try item.number("speed", 0.01...10) {
                steps.apply(.sequence(id, .setSpeed([first.id], Rational(Int64((speed * 1000).rounded()), 1000))))
            }
            if let length = try item.time("fit_duration", rate) { steps.apply(.sequence(id, .setDuration([first.id], length))) }
            if let reversed = try item.bool("reversed") { steps.apply(.sequence(id, .setReversed([first.id], reversed))) }
            if let slip = try item.time("slip", rate) { steps.apply(.sequence(id, .slip(first.id, by: slip))) }
            if let cut = try item.time("trim_start", rate) {
                steps.apply(.sequence(id, ripple ? .ripple(first.id, .start, by: cut, alone: alone) : .trim(first.id, .start, by: cut, alone: alone)))
            }
            if let cut = try item.time("trim_end", rate) {
                let offset = Rational.zero - cut
                steps.apply(.sequence(id, ripple ? .ripple(first.id, .end, by: offset, alone: alone) : .trim(first.id, .end, by: offset, alone: alone)))
            }
            let start = try item.time("start", rate), track = try item.track("track")
            if start != nil || track != nil {
                guard start ?? .zero >= .zero else { throw AgentError("start cannot be before 0") }
                guard track.map({ $0.kind == place.kind }) ?? true else { throw AgentError("Clip \(text) is \(place.kind.rawValue), and cannot go on \(Arguments.name(track!.kind, track!.index))") }
                let clip = try now(steps), from = steps.project.sequences[0].place(of: first.id)!.track
                if let track { try Finder(steps.project).free(track.kind, track.index) }
                let shift = (track?.index ?? from) - from
                steps.apply(.sequence(id, .move([first.id], by: (start ?? clip.start) - clip.start, videoTracks: place.kind == .video ? shift : 0,
                                                audioTracks: place.kind == .audio ? shift : 0, addingTracks: true)))
            }
            if let volume = try item.number("volume", 0...Clip.loudest) {
                let group = steps.project.sequences[0].withLinked([first.id])
                let sounds = place.kind == .audio ? [first.id] : Set(steps.project.sequences[0].clips(group, .audio).map(\.id))
                guard !sounds.isEmpty else { throw AgentError("Clip \(text) has no sound") }
                steps.apply(.sequence(id, .setVolume(sounds, volume)))
            }
            try transform(item, text, first.id, place.kind, id, &steps)
            _ = try now(steps)
        }
        return changed(touched, steps)
    }

    private func transform(_ item: Arguments, _ text: String, _ clip: UUID, _ kind: TrackKind, _ sequence: UUID, _ steps: inout ProjectStore.Steps) throws {
        guard var t = steps.project.sequences[0].clip(clip)?.transform else { return }
        let before = t
        // Crops are of the picture as it will be, so mirroring comes first.
        if let on = try item.bool("flip_h") { t.setFlippedHorizontally(on) }
        if let on = try item.bool("flip_v") { t.setFlippedVertically(on) }
        if let v = try item.number("x", -100_000...100_000) { t.x = v }
        if let v = try item.number("y", -100_000...100_000) { t.y = v }
        if let v = try item.number("scale", ClipTransform.scales) { t.scale = v }
        if let v = try item.number("rotation", -36_000...36_000) { t.rotation = v }
        if let v = try item.number("opacity", 0...1) { t.opacity = v }
        if let v = try item.number("crop_left", 0...1) { t.cropLeft = v }
        if let v = try item.number("crop_top", 0...1) { t.cropTop = v }
        if let v = try item.number("crop_right", 0...1) { t.cropRight = v }
        if let v = try item.number("crop_bottom", 0...1) { t.cropBottom = v }
        guard t != before else { return }
        guard kind == .video else { throw AgentError("Clip \(text) is sound, with no picture to place. Use the clip linked to it.") }
        steps.apply(.sequence(sequence, .setTransforms([clip: t], name: "Change Clips")))
    }

    // MARK: Cutting

    private func split(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let find = Finder(steps.project), rate = find.sequence.format.frameRate, id = find.sequence.id
        let times = try times(a, rate), asked = try find.clips(a, "clip_ids")
        guard !times.isEmpty else { throw AgentError("times is needed") }
        let before = Set(find.sequence.allClips.map(\.id))
        var cut = find.sequence.withLinked(asked)
        // From the last, so the clips given stay the ones the earlier times
        // are in.
        for time in times.sorted(by: >) {
            let under = steps.project.sequences[0].clips(at: time)
            let targets = asked.isEmpty ? under : cut.intersection(under)
            guard !targets.isEmpty else { continue }
            steps.apply(.sequence(id, .split(targets, at: time)))
            cut.formUnion(targets)
        }
        let after = steps.project.sequences[0].allClips.map(\.id)
        guard after.count > before.count else { throw AgentError("There is no clip to cut there, or its track is locked.") }
        return changed(cut.union(Set(after).subtracting(before)).intersection(after), steps)
    }

    /// `times`, as numbers or timecodes.
    func times(_ a: Arguments, _ rate: FrameRate) throws -> [Rational] {
        guard let given = a["times"] else { return [] }
        return try (given.array ?? [given]).map { try Arguments(["times": $0]).neededTime("times", rate) }
    }

    private func removeRanges(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let sequence = steps.project.sequences[0], rate = sequence.format.frameRate
        let asked = try a.objects("ranges").map { item in
            let from = try item.neededTime("from", rate), to = try item.neededTime("to", rate)
            guard from >= .zero, from < to else { throw AgentError("Each range needs from before to, neither before 0") }
            return from..<to
        }.sorted { $0.lowerBound < $1.lowerBound }
        guard !asked.isEmpty else { throw AgentError("ranges is needed") }
        var joined: [Range<Rational>] = []
        for range in asked {
            if let last = joined.last, range.lowerBound <= last.upperBound {
                joined[joined.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                joined.append(range)
            }
        }
        for range in joined.reversed() { steps.apply(.sequence(sequence.id, .removeRange(range))) }
        guard steps.project.sequences[0] != sequence else { throw AgentError("Nothing on an unlocked track is in those ranges.") }
        let after = steps.project.sequences[0]
        return ["removed": Outline.seconds(sequence.duration - after.duration), "duration": Outline.seconds(after.duration),
                "clip_count": .number(Double(after.allClips.count))]
    }

    private func delete(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let find = Finder(steps.project), sequence = find.sequence, id = sequence.id
        func all(_ key: String, among known: [UUID]) throws -> Set<UUID> {
            let known = Set(known)
            return Set(try a.strings(key).map {
                guard let id = find.ids.find($0), known.contains(id) else { throw AgentError("\(key): there is no \($0)") }
                return id
            })
        }
        let clips = try find.clips(a, "clip_ids")
        for place in clips.compactMap(sequence.place(of:)) { try find.free(place.kind, place.track) }
        let markers = try all("marker_ids", among: sequence.markers.map(\.id))
        let comments = try all("comment_ids", among: sequence.comments.map(\.id))
        let transitions = try all("transition_ids", among: sequence.videoTracks.flatMap(\.clips).flatMap { [$0.transitionIn?.id, $0.transitionOut?.id].compactMap { $0 } })
        let media = try all("media_ids", among: steps.project.media.map(\.id))
        guard !(clips.isEmpty && markers.isEmpty && comments.isEmpty && transitions.isEmpty && media.isEmpty) else {
            throw AgentError("Say what to delete: clip_ids, marker_ids, comment_ids, transition_ids or media_ids")
        }
        let used = sequence.allClips.filter { media.contains($0.mediaID) && !clips.contains($0.id) }.count
        if used > 0, try a.bool("with_clips") != true {
            throw AgentError("That media is used by \(used) clip\(used == 1 ? "" : "s") on the timeline. with_clips deletes them too.")
        }
        if !transitions.isEmpty { steps.apply(.sequence(id, .removeTransitions(transitions))) }
        if !markers.isEmpty { steps.apply(.sequence(id, .removeMarkers(markers))) }
        if !comments.isEmpty { steps.apply(.sequence(id, .removeComments(comments))) }
        if !clips.isEmpty { steps.apply(.sequence(id, try a.bool("close_gaps") == true ? .rippleDelete(clips) : .remove(clips))) }
        if !media.isEmpty { steps.apply(.removeMedia(Array(media))) }
        let after = steps.project.sequences[0]
        return ["clips_deleted": .number(Double(sequence.allClips.count - after.allClips.count)), "duration": Outline.seconds(after.duration)]
    }

    // MARK: Arranging

    private enum Arranging: String, CaseIterable { case duplicate, link, detach, freeze, close_gap }

    private static func title(ofArranging a: Arguments) -> String {
        switch try? a.choice("do", Arranging.self) {
        case .duplicate: "Duplicate Clips"
        case .link: "Link"
        case .detach: "Detach Audio"
        case .freeze: "Freeze Frame"
        case .close_gap: "Close Gap"
        case nil: "Arrange"
        }
    }

    private func arrange(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        guard let what = try a.choice("do", Arranging.self) else { throw AgentError("do is needed: duplicate, link, detach, freeze or close_gap") }
        let find = Finder(steps.project), sequence = find.sequence, id = sequence.id, rate = sequence.format.frameRate
        let clips = try find.clips(a, "clip_ids")
        if what != .close_gap, clips.isEmpty { throw AgentError("clip_ids is needed") }
        switch what {
        case .duplicate:
            let copies = sequence.besideOriginals(sequence.copies(of: clips))
            steps.apply(.sequence(id, .duplicate(copies)))
            return changed(Set(copies.map(\.clip.id)), steps)
        case .link:
            guard clips.count > 1 else { throw AgentError("Two clips or more are needed to link") }
            steps.apply(.sequence(id, .link(clips)))
            return changed(clips, steps)
        case .detach:
            guard sequence.hasLinks(clips) else { throw AgentError("Those clips are not linked") }
            steps.apply(.sequence(id, .detach(clips)))
            return changed(sequence.withLinked(clips), steps)
        case .freeze:
            let time = try a.neededTime("time", rate)
            guard clips.count == 1, let clip = sequence.clip(clips.first!), let place = sequence.place(of: clip.id), place.kind == .video,
                  clip.start <= time, time < clip.end, !clip.isFreeze else { throw AgentError("freeze needs one video clip, and a time inside it") }
            try find.free(.video, place.track)
            steps.apply(.sequence(id, .freezeFrame(clip.id, at: time)))
            let made = steps.project.sequences[0].videoTracks.flatMap(\.clips).filter { $0.isFreeze && $0.start == time && sequence.clip($0.id) == nil }
            return changed(Set(made.map(\.id)), steps)
        case .close_gap:
            let time = try a.neededTime("time", rate)
            guard let track = try a.track("track") else { throw AgentError("track is needed") }
            guard sequence.gap(at: time, track.kind, track: track.index) != nil else { throw AgentError("There is no gap there") }
            steps.apply(.sequence(id, .closeGap(at: time, track.kind, track: track.index)))
            guard steps.project.sequences[0] != sequence else { throw AgentError("Clips on another track are in the way of closing it") }
            return ["duration": Outline.seconds(steps.project.sequences[0].duration)]
        }
    }

    private enum Edge: String, CaseIterable { case start, end }

    private func setTransitions(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let items = try a.objects("transitions"), find = Finder(steps.project), id = find.sequence.id
        guard !items.isEmpty else { throw AgentError("transitions is needed") }
        var added: [TransitionPlacement] = []
        for item in items {
            let text = try item.needed("clip_id"), (clip, place) = try find.freeClip(text)
            guard place.kind == .video else { throw AgentError("Clip \(text) is sound. Transitions go on video clips; the sound follows.") }
            guard let edge = try item.choice("edge", Edge.self) else { throw AgentError("edge is needed: start or end") }
            var transition = Transition()
            if let kind = try item.choice("kind", Transition.Kind.self) { transition.kind = kind }
            if let length = try item.time("duration", find.sequence.format.frameRate) {
                guard length > .zero, length <= Rational(60) else { throw AgentError("duration must be over 0 and at most 60 seconds") }
                transition.duration = length
            }
            if let colour = item.string("colour") {
                guard colour.wholeMatch(of: /#[0-9A-Fa-f]{6}/) != nil else { throw AgentError("colour must be like #RRGGBB") }
                transition.colour = colour.uppercased()
            }
            if let direction = try item.choice("direction", Transition.Direction.self) { transition.direction = direction }
            added.append(TransitionPlacement(transition, clip: clip.id, edge: edge == .start ? .start : .end))
        }
        steps.apply(.sequence(id, .addTransitions(added)))
        // One at a cut is held by the clip after it.
        let new = Set(added.map(\.transition.id))
        let holders = steps.project.sequences[0].videoTracks.flatMap(\.clips)
            .filter { ($0.transitionIn.map { new.contains($0.id) } ?? false) || ($0.transitionOut.map { new.contains($0.id) } ?? false) }
        return changed(Set(holders.map(\.id)), steps)
    }

    // MARK: Markers, comments, tracks and settings

    private func setMarkers(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let items = try a.objects("markers"), find = Finder(steps.project), sequence = find.sequence, id = sequence.id
        guard !items.isEmpty else { throw AgentError("markers is needed") }
        var touched = Set<UUID>()
        for item in items {
            let time = try item.time("time", sequence.format.frameRate)
            guard time ?? .zero >= .zero else { throw AgentError("time cannot be before 0") }
            if let text = item.string("id") {
                guard let marker = find.ids.find(text), sequence.markers.contains(where: { $0.id == marker }) else { throw AgentError("There is no marker \(text)") }
                if let time { steps.apply(.sequence(id, .moveMarker(marker, to: time))) }
                if let name = item.string("name") { steps.apply(.sequence(id, .renameMarker(marker, name))) }
                touched.insert(marker)
            } else {
                guard let time else { throw AgentError("time is needed for a new marker") }
                let marker = Marker(time: time, name: item.string("name") ?? "")
                steps.apply(.sequence(id, .addMarker(marker)))
                touched.insert(marker.id)
            }
        }
        return ["markers": Outline(steps.project).markers(steps.project.sequences[0].markers.filter { touched.contains($0.id) })]
    }

    /// The undo step's name, as the same change by hand is called.
    private static func title(ofComments a: Arguments) -> String {
        guard let items = try? a.objects("comments"), !items.isEmpty else { return "Change Comments" }
        let many = items.count == 1 ? "" : "s"
        if items.allSatisfy({ !$0.has("id") }) { return "Add Comment\(many)" }
        if items.allSatisfy({ (try? $0.bool("resolved")) == true && !$0.has("text") }) { return "Resolve Comment\(many)" }
        return "Change Comments"
    }

    /// Notes left for the person, and theirs changed or resolved. A new one
    /// lands on the frame the playhead is on, held to the last one, as the
    /// Comment tool's do.
    private func setComments(_ a: Arguments, at playhead: Rational, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let items = try a.objects("comments"), find = Finder(steps.project), sequence = find.sequence, id = sequence.id
        let rate = sequence.format.frameRate, last = max(sequence.duration - rate.frameDuration, .zero)
        guard !items.isEmpty else { throw AgentError("comments is needed") }
        var touched = Set<UUID>()
        for item in items {
            let words = item.string("text")?.trimmingCharacters(in: .whitespacesAndNewlines), resolved = try item.bool("resolved")
            if let words, words.isEmpty { throw AgentError("text cannot be empty. delete takes a comment away.") }
            if let text = item.string("id") {
                guard let known = find.ids.find(text), var comment = steps.project.sequences[0].comments.first(where: { $0.id == known }) else {
                    throw AgentError("There is no comment \(text). get_project lists them.")
                }
                guard words != nil || resolved != nil else { throw AgentError("Give comment \(text) new text, or resolved") }
                if let words { comment.text = words }
                if let resolved { comment.isResolved = resolved }
                steps.apply(.sequence(id, .updateComments([comment])))
                touched.insert(known)
            } else {
                guard let words else { throw AgentError("text is needed for a new comment") }
                let time = try item.time("time", rate) ?? playhead
                guard time >= .zero else { throw AgentError("time cannot be before 0") }
                func share(_ key: String, _ size: Int) throws -> Double {
                    let half = Double(size) / 2
                    return (try item.number(key, -half...half) ?? 0) / Double(size) + 0.5
                }
                let start = min(time, last).floored(to: rate)
                // Up to a frame long is a comment on that frame, as by hand.
                let end = min(try item.time("end", rate) ?? start, sequence.duration)
                guard try item.time("end", rate).map({ $0 >= time }) ?? true else { throw AgentError("end cannot be before time") }
                let comment = Comment(text: words, time: start, duration: end - start > rate.frameDuration ? end - start : .zero,
                                      point: .init(try share("x", sequence.format.width), try share("y", sequence.format.height)), isResolved: resolved ?? false)
                steps.apply(.sequence(id, .addComment(comment)))
                touched.insert(comment.id)
            }
        }
        return ["comments": Outline(steps.project).comments(steps.project.sequences[0].commentsNewestFirst.filter { touched.contains($0.id) })]
    }

    private func setTracks(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let items = try a.objects("tracks"), id = steps.project.sequences[0].id
        guard !items.isEmpty else { throw AgentError("tracks is needed") }
        for item in items {
            guard let (kind, index) = try item.track("track") else { throw AgentError("track is needed, such as V1") }
            while steps.project.sequences[0].tracks(kind).count <= index { steps.apply(.sequence(id, .addTrack(kind))) }
            let switches: [(String, TrackSwitch, TrackKind?)] = [("muted", .muted, .audio), ("solo", .solo, .audio), ("hidden", .hidden, .video), ("locked", .locked, nil)]
            for (key, what, only) in switches {
                guard let on = try item.bool(key) else { continue }
                guard only == nil || only == kind else { throw AgentError("\(key) is for \(only!.rawValue) tracks") }
                steps.apply(.sequence(id, .setTrack(kind, index, what, on)))
            }
        }
        let after = steps.project.sequences[0]
        return ["video_tracks": .number(Double(after.videoTracks.count)), "audio_tracks": .number(Double(after.audioTracks.count))]
    }

    private static let rates: [FrameRate] = [.film, .fps24, .fps25, .ntsc30, .fps30, .fps50, .ntsc60, .fps60]

    private func setSequence(_ a: Arguments, _ steps: inout ProjectStore.Steps) throws -> JSONValue {
        let sequence = steps.project.sequences[0]
        var format = sequence.format
        // As Project Settings takes them: 16 to 8192, even.
        if let width = try a.int("width", 16...8192) { format.width = width / 2 * 2 }
        if let height = try a.int("height", 16...8192) { format.height = height / 2 * 2 }
        if let fps = try a.number("fps", 1...240) {
            guard let rate = Self.rates.min(by: { abs($0.perSecond.seconds - fps) < abs($1.perSecond.seconds - fps) }), abs(rate.perSecond.seconds - fps) < 0.012 else {
                throw AgentError("fps must be one of \(Self.rates.map(\.description).joined(separator: ", "))")
            }
            format.frameRate = rate
        }
        if let range = try a.choice("dynamic_range", DynamicRange.self) { format.dynamicRange = range }
        if format != sequence.format { steps.apply(.sequence(sequence.id, .chooseFormat(format))) }
        if let fade = try a.number("soft_fade", 0...10) { steps.apply(.sequence(sequence.id, .setSoftFade(Rational(seconds: fade, denominator: 1000)))) }
        return ["width": .number(Double(format.width)), "height": .number(Double(format.height)), "fps": .string(format.frameRate.description),
                "dynamic_range": .string(format.dynamicRange.rawValue), "soft_fade": Outline.seconds(steps.project.sequences[0].softFade)]
    }
}
