import AppKit
import Theme
import ThreadEditing
import ThreadModel

/// What the ⌘K card offers in a project: the tools, the timeline's own
/// commands, every menu command that can run now, the project's files,
/// clips and markers by name, and what is typed directly (a time to go to,
/// a value for the selected clips). Twine's card has actions, presets,
/// scenes and layers in the places of the last three.
extension EditorModel {
    func searchSource() -> SearchSource {
        var sections = [SearchSection(title: "Tools", items: toolItems()),
                        SearchSection(title: "Timeline", items: timelineItems())]
        // The tools are listed above, by themselves.
        sections += MainMenu.searchSections(except: [#selector(EditorWindowController.pickSelectTool(_:)),
                                                     #selector(EditorWindowController.pickTrimTool(_:)),
                                                     #selector(EditorWindowController.pickBladeTool(_:)),
                                                     #selector(EditorWindowController.pickTextTool(_:)),
                                                     #selector(EditorWindowController.pickCommentTool(_:))])
        sections.append(SearchSection(title: "Media", items: mediaItems()))
        sections.append(SearchSection(title: "Clips", items: clipItems()))
        sections.append(SearchSection(title: "Markers", items: markerItems()))
        return SearchSource(sections: sections.filter { !$0.items.isEmpty }, typed: { [weak self] in self?.typedItems($0) ?? [] },
                            recentsKey: "searchRecents.editor")
    }

    private func toolItems() -> [SearchItem] {
        Tool.allCases.map { tool in
            SearchItem(id: "tool.\(tool.rawValue)", title: tool.title, icon: tool.icon, shortcut: tool.key,
                       isOn: self.tool == tool, keywords: ["tool"], run: { [weak self] in self?.tool = tool })
        }
    }

    /// The timeline's right-click commands that need no place clicked.
    private func timelineItems() -> [SearchItem] {
        var items: [SearchItem] = []
        func add(_ title: String, icon: Icon, isOn: Bool = false, keywords: [String] = [], _ run: @escaping (EditorModel) -> Void) {
            items.append(SearchItem(id: "timeline.\(title)", title: title, icon: icon, isOn: isOn,
                                    keywords: keywords + ["timeline"], run: { [weak self] in if let self { run(self) } }))
        }
        add("Add Video Track", icon: .video) { $0.addTrack(.video) }
        add("Add Audio Track", icon: .audio, keywords: ["sound"]) { $0.addTrack(.audio) }
        if sequence.hasEmptyTracks { add("Delete Empty Tracks", icon: .trash, keywords: ["remove"]) { $0.removeEmptyTracks() } }
        let tracks = sequence.videoTracks + sequence.audioTracks
        if tracks.contains(where: { !$0.isCollapsed }) { add("Collapse All Tracks", icon: .chevronUp) { $0.setAllCollapsed(true) } }
        if tracks.contains(where: \.isCollapsed) { add("Expand All Tracks", icon: .chevronDown) { $0.setAllCollapsed(false) } }
        if project.firstPictureTime != nil {
            add("Use This Frame as Thumbnail", icon: .image, isOn: project.thumbnailMoment == playheadFrame) {
                $0.setThumbnailFrame($0.playheadFrame)
            }
        }
        if project.thumbnailTime != nil { add("Use First Frame as Thumbnail", icon: .image) { $0.setThumbnailFrame(nil) } }
        let files = Set(sequence.clips(selection).filter { $0.text == nil }.map(\.mediaID))
        if !files.isEmpty { add("Show Clip in Finder", icon: .folderOpen, keywords: ["reveal"]) { $0.showInFinder(files) } }
        return items
    }

    // MARK: Finding

    /// Every file by name, picked in the library when chosen; and finding
    /// the missing ones, while there are any.
    private func mediaItems() -> [SearchItem] {
        var items: [SearchItem] = []
        if !missing.isEmpty, work == nil {
            items.append(SearchItem(id: "media.locate", title: "Locate Missing Files…", icon: .search, keywords: ["relink", "find"],
                                    run: { [weak self] in self?.locate(self?.firstMissing()) }))
        }
        return items + project.media.map { asset in
            let id = asset.id
            return SearchItem(id: "media.\(id.uuidString)", title: asset.name, icon: Self.icon(of: asset.kind),
                              onlyWhenSearching: true, run: { [weak self] in
                guard let self, self.asset(id) != nil else { return }
                showLibrary = true
                focus = .library
                selectedMedia = [id]
                libraryFolds.remove(.media)
                revealedMedia = id
            })
        }
    }

    /// Every clip by its file's name, with its track and where it starts: a
    /// picture with its sound is one. Chosen, it is selected with the
    /// playhead at its start.
    private func clipItems() -> [SearchItem] {
        let files = Dictionary(project.media.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let pictures = Set(sequence.videoTracks.flatMap(\.clips).compactMap(\.linkID))
        func items(_ tracks: [Track], _ letter: String, _ wanted: (Clip) -> Bool) -> [SearchItem] {
            tracks.enumerated().flatMap { index, track in
                track.clips.filter(wanted).compactMap { clip -> SearchItem? in
                    guard let name = clip.text?.name ?? files[clip.mediaID]?.name else { return nil }
                    let id = clip.id
                    return SearchItem(id: "clip.\(id.uuidString)", title: name,
                                      detail: "\(letter)\(index + 1) at \(timecode(clip.start))",
                                      icon: files[clip.mediaID].map { Self.icon(of: $0.kind) } ?? .text, onlyWhenSearching: true, run: { [weak self] in
                        guard let self, let clip = sequence.clip(id) else { return }
                        goTo(clip.start)
                        focus = .timeline
                        selection = sequence.withLinked([id])
                    })
                }
            }
        }
        return items(sequence.videoTracks, "V") { _ in true }
            + items(sequence.audioTracks, "A") { $0.linkID.map { !pictures.contains($0) } ?? true }
    }

    /// Every marker by name: chosen, it is selected with the playhead on it.
    private func markerItems() -> [SearchItem] {
        sequence.markers.map { marker in
            let id = marker.id
            return SearchItem(id: "marker.\(id.uuidString)", title: marker.name.isEmpty ? "Marker" : marker.name,
                              detail: timecode(marker.time), icon: .keyframe, onlyWhenSearching: true, run: { [weak self] in
                guard let self, let marker = sequence.markers.first(where: { $0.id == id }) else { return }
                goTo(marker.time)
                focus = .timeline
                selectMarker(id)
            })
        }
    }

    private static func icon(of kind: MediaKind) -> Icon {
        switch kind {
        case .video: .video
        case .audio: .audio
        case .image: .image
        case .twine: .easing
        }
    }

    // MARK: Typed values

    /// What the typed words ask for directly: a time or frame to go to, or a
    /// value for the selected clips (`opacity 50`, `speed 200`, `length 6s`).
    private func typedItems(_ text: String) -> [SearchItem] {
        func going(to time: Rational, _ title: String? = nil) -> SearchItem {
            let time = min(max(time.rounded(to: rate), .zero), max(sequenceEnd, .zero)).floored(to: rate)
            return SearchItem(id: "typed.time", title: title ?? "Go to \(timecode(time))", icon: .play,
                              run: { [weak self] in self?.goTo(time) })
        }
        return TypedEntry.parse(text).compactMap { entry in
            switch entry {
            case .time(let seconds): return going(to: Self.fraction(seconds))
            case .timecode(let written): return Timecode.time(written, rate: rate).map { going(to: $0) }
            case .frame(let n):
                let last = (sequenceEnd / rate.frameDuration).seconds.rounded()
                let frame = min(Int64(n), Int64(max(last, 0)))
                return going(to: Rational(frame) * rate.frameDuration, "Go to Frame \(frame)")
            case .property(let property, let v):
                let clips = typedTargets(property, v)
                guard !clips.isEmpty else { return nil }
                // A picture and its sound are one clip to whoever reads this.
                let count = Set(clips.map { $0.linkID ?? $0.id }).count
                return SearchItem(id: "typed.\(property.rawValue)", title: "Set \(property.title) to \(reading(property, v))",
                                  detail: count == 1 ? clips[0].text?.name ?? asset(clips[0].mediaID)?.name : "\(count) clips",
                                  icon: Self.icon(of: property), run: { [weak self] in self?.setTyped(property, v) })
            }
        }
    }

    private func goTo(_ time: Rational) {
        isPlaying = false
        setPlayhead(time)
    }

    /// To a thousandth, which is finer than a frame.
    private static func fraction(_ v: Double) -> Rational { Rational(Int64((v * 1000).rounded()), 1000) }

    /// The selected clips `property` can be set to `value` on, as the
    /// inspector would take it; nothing on a locked track.
    private func typedTargets(_ property: TypedProperty, _ value: Double) -> [Clip] {
        guard focus == .timeline, !selection.isEmpty else { return [] }
        let locked = Set((sequence.videoTracks + sequence.audioTracks).filter(\.isLocked).flatMap(\.clips).map(\.id))
        let ids = selection.subtracting(locked)
        switch property {
        case .x, .y, .rotation: return pictureClips(ids)
        case .scale: return ClipTransform.scales.contains(value / 100) ? pictureClips(ids) : []
        case .opacity: return (0...100).contains(value) ? pictureClips(ids) : []
        case .volume: return (0...Clip.loudest * 100).contains(value) ? soundClips(ids).filter { !locked.contains($0.id) } : []
        case .speed: return (1...1000).contains(value) ? timedClips(ids) : []
        case .duration:
            let length = typedLength(value)
            let clips = timedClips(ids)
            // A picture answers for the sound linked to it.
            let links = Set(clips.filter { asset($0.mediaID)?.kind == .video && sequence.place(of: $0.id)?.kind == .video }.compactMap(\.linkID))
            let shown = clips.filter { sequence.place(of: $0.id)?.kind == .video || $0.linkID.map { !links.contains($0) } ?? true }
            return shown.allSatisfy { $0.speed(lasting: length) != nil } ? shown : []
        }
    }

    /// The clips among `ids` that have a speed: video and sound, not
    /// pictures or freeze frames.
    private func timedClips(_ ids: Set<UUID>) -> [Clip] {
        sequence.clips(ids).filter { $0.hasSpeed && asset($0.mediaID)?.kind != .image }
    }

    private func typedLength(_ seconds: Double) -> Rational { max(Self.fraction(seconds).rounded(to: rate), rate.frameDuration) }

    /// Sets the value as typing it in the inspector does: one undo step.
    private func setTyped(_ property: TypedProperty, _ v: Double) {
        let ids = Set(typedTargets(property, v).map(\.id))
        guard !ids.isEmpty else { return NSSound.beep() }
        switch property {
        case .x: setTransform(ids, "Move") { $0.x = v }
        case .y: setTransform(ids, "Move") { $0.y = v }
        case .scale: setTransform(ids, "Change Scale") { $0.scale = v / 100 }
        case .rotation: setTransform(ids, "Rotate") { $0.rotation = v }
        case .opacity: setTransform(ids, "Change Opacity") { $0.opacity = v / 100 }
        case .volume: setVolume(ids, v / 100)
        case .speed: setSpeed(ids, Rational(Int64((v * 10).rounded()), 1000))
        case .duration: setDuration(ids, typedLength(v))
        }
    }

    /// The value as the inspector shows it, with its unit.
    private func reading(_ property: TypedProperty, _ v: Double) -> String {
        let number = v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        switch property {
        case .scale, .opacity, .volume, .speed: return number + "%"
        case .rotation: return number + "°"
        case .duration: return timecode(typedLength(v))
        case .x, .y: return number + " px"
        }
    }

    private static func icon(of property: TypedProperty) -> Icon {
        switch property {
        case .x, .y: .move
        case .scale: .scale
        case .rotation: .rotate
        case .opacity: .opacity
        case .volume: .speaker
        case .speed, .duration: .stopwatch
        }
    }
}
