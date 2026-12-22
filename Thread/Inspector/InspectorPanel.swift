import SwiftUI
import Theme
import ThreadEditing
import ThreadModel

/// The right panel: what is selected. Clips on the timeline show their
/// place and their link; a file in the library shows what was read from it;
/// with nothing selected, the sequence's settings and the project's.
struct InspectorPanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        if editor.versions != nil { VersionsPanel(editor: editor) } else { selected }
    }

    private var selected: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch shown {
                case .clips(let ids):
                    ClipSection(editor: editor, ids: ids)
                    let clips = ids.compactMap { editor.sequence.clip($0) }
                    if let freeze = clips.first, clips.count == 1, freeze.isFreeze {
                        PanelDivider()
                        FreezeSection(editor: editor, clip: freeze)
                    } else {
                        let sound = editor.soundClips(ids)
                        if !sound.isEmpty {
                            PanelDivider()
                            SoundSection(editor: editor, clips: sound)
                        }
                        let timed = clips.filter { !$0.isFreeze && editor.asset($0.mediaID).map { $0.kind != .image } ?? false }
                        if !timed.isEmpty {
                            PanelDivider()
                            SpeedSection(editor: editor, clips: timed)
                        }
                    }
                case .transition(let placed): TransitionSection(editor: editor, placed: placed)
                case .marker(let marker): MarkerSection(editor: editor, marker: marker)
                case .file(let asset): FileSection(editor: editor, asset: asset)
                case .sequence:
                    SequenceSection(editor: editor)
                    PanelDivider()
                    ProjectSection(editor: editor)
                    PanelDivider()
                    ViewerSection()
                }
            }
        }
        .environment(\.scrubbing, Scrubbing(begin: { _ in editor.beginLive() }, end: { editor.endLive() }))
    }

    private enum Shown {
        case clips(Set<UUID>)
        case transition(PlacedTransition)
        case marker(Marker)
        case file(MediaAsset)
        case sequence
    }

    private var shown: Shown {
        switch editor.focus {
        case .timeline:
            let ids = editor.selection.filter { editor.sequence.clip($0) != nil }
            if !ids.isEmpty { return .clips(ids) }
            if let id = editor.selectedTransition, let placed = editor.sequence.placedTransition(id) { return .transition(placed) }
            if let id = editor.selectedMarker, let marker = editor.sequence.markers.first(where: { $0.id == id }) { return .marker(marker) }
        case .library:
            if editor.selectedMedia.count == 1, let asset = editor.asset(editor.selectedMedia.first!) { return .file(asset) }
        }
        return .sequence
    }
}

/// Rows of a section, under its name.
private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title)
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, Theme.panelPad)
                .padding(.bottom, Theme.panelPad)
        }
    }
}

/// A label and its value, read only.
private struct Fact: View {
    let label: String
    let value: String
    var tint: Color = Theme.inkPrimary

    var body: some View {
        LabeledRow(label: label) {
            Text(value)
                .font(ThemeFont.label)
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(value)
        }
    }
}

// MARK: Clips

private struct ClipSection: View {
    let editor: EditorModel
    let ids: Set<UUID>

    var body: some View {
        let clips = ids.compactMap { id in editor.sequence.clip(id).map { (id, $0) } }.sorted { $0.1.start < $1.1.start }
        let linked = editor.sequence.hasLinks(ids)
        let kinds = Set(ids.compactMap { editor.sequence.place(of: $0)?.kind })
        Section(title: clips.count == 1 ? "Clip" : "\(clips.count) Clips") {
            if clips.count == 1 || (clips.count == 2 && linked && kinds.count == 2), let first = clips.first?.1 {
                let rate = editor.rate
                Fact(label: "File", value: editor.asset(first.mediaID)?.name ?? "Missing",
                     tint: editor.missing.contains(first.mediaID) ? Theme.inkDanger : Theme.inkPrimary)
                Fact(label: "Start", value: Timecode.string(first.start, rate: rate))
                Fact(label: "Length", value: Timecode.string(first.duration, rate: rate))
                Fact(label: "End", value: Timecode.string(first.end, rate: rate))
                Fact(label: "From file", value: Timecode.string(first.sourceStart, rate: rate))
                    .help("Where the clip starts in its file")
            } else {
                let start = clips.map(\.1.start).min() ?? .zero
                let end = clips.map(\.1.end).max() ?? .zero
                Fact(label: "From", value: Timecode.string(start, rate: editor.rate))
                Fact(label: "To", value: Timecode.string(end, rate: editor.rate))
            }
            let stills = clips.allSatisfy { editor.asset($0.1.mediaID)?.kind == .image }
            Fact(label: "Sound", value: linked ? "Linked" : stills ? "None" : kinds == [.video] ? "None or detached" : "Detached",
                 tint: linked ? Theme.inkPrimary : Theme.inkSecondary)
            HStack(spacing: Theme.space8) {
                if linked {
                    PanelButton(title: "Detach Audio") { editor.detachAudio(ids) }
                        .help("Parts the picture from its sound, so each moves on its own (⌃⇧S)")
                } else if kinds.count == 2 {
                    PanelButton(title: "Link") { editor.link(ids) }
                        .help("Joins the selected clips, so they move together")
                }
            }
            .padding(.top, Theme.space8)
        }
    }
}

// MARK: Sound

/// The selected clips' sound: its volume as a percentage, 100% as the file
/// has it. Shown when any selected clip has sound, linked or its own
/// (Thread DS page 232:2, approved 22 December 2026). No decibels, pan or meter: Thread is meant to be
/// simple (the user, 22 December 2026).
private struct SoundSection: View {
    let editor: EditorModel
    let clips: [Clip]

    var body: some View {
        let ids = Set(clips.map(\.id))
        Section(title: "Sound") {
            LabeledRow(label: "Volume") {
                UnitField(value: (clips[0].volume * 100).rounded(), suffix: "%", step: 1,
                          accepts: { $0 >= 0 && $0 <= Clip.loudest * 100 },
                          mixed: Set(clips.map(\.volume)).count > 1) {
                    editor.setVolume(ids, $0 / 100)
                }
                .help("How loud the sound is: 100% as the file has it, 0% silent, up to 200%")
            }
        }
    }
}

// MARK: Speed

/// The selected clips' speed and direction (Thread DS page "Transitions and
/// speed", approved 22 December 2026): a percentage typed or picked from
/// its menu, and Reverse. Shown for clips of video or sound, under Sound.
private struct SpeedSection: View {
    let editor: EditorModel
    let clips: [Clip]
    @Environment(MenuHost.self) private var menus
    @State private var menuFrame: CGRect = .zero

    var body: some View {
        let ids = Set(clips.map(\.id))
        let speeds = Set(clips.map(\.speed))
        let reversed = clips.allSatisfy(\.isReversed)
        Section(title: "Speed") {
            LabeledRow(label: "Speed") {
                HStack(spacing: Theme.space4) {
                    UnitField(value: (clips[0].speed.seconds * 100 * 10).rounded() / 10, decimals: 1, suffix: speeds.count > 1 ? "" : "%", step: 1,
                              accepts: { $0 >= 1 && $0 <= 1000 }, mixed: speeds.count > 1) {
                        editor.setSpeed(ids, Rational(Int64(($0 * 10).rounded()), 1000))
                    }
                    .frame(width: Theme.speedField)
                    .help("How fast the clip plays. Slower makes it longer and pushes the clips after it later.")
                    IconButton(icon: .chevronDown, help: "Common speeds", size: Theme.control) {
                        menus.show(Self.presets.map { percent in
                            let speed = Rational(Int64(percent), 100)
                            return MenuEntry.item("\(percent)%", checked: speeds == [speed]) { editor.setSpeed(ids, speed) }
                        }, at: CGPoint(x: menuFrame.maxX - Theme.cardWidth / 2, y: menuFrame.maxY + Theme.space4))
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menuFrame = $0 }
                }
            }
            // Some reversed and some not reads Off; turning it on reverses
            // them all (settled 22 December 2026).
            ToggleRow(label: "Reverse", isOn: reversed) { editor.setReversed(ids, !reversed) }
                .help("Plays the clip backwards.")
        }
    }

    static let presets = [25, 50, 100, 200, 400]
}

/// A freeze frame: how long its still is held.
private struct FreezeSection: View {
    let editor: EditorModel
    let clip: Clip

    var body: some View {
        Section(title: "Freeze Frame") {
            LabeledRow(label: "Duration") {
                TimecodeField(value: clip.duration, rate: editor.rate, accepts: { $0 >= editor.rate.frameDuration }) {
                    editor.ripple(clip.id, .end, by: $0 - clip.duration)
                }
                .help("How long the still is held. Changing it moves the clips after it.")
            }
        }
    }
}

// MARK: A transition

/// The selected transition, alone in the inspector: its kind, length, and
/// for a dip its colour, for a wipe its direction.
private struct TransitionSection: View {
    let editor: EditorModel
    let placed: PlacedTransition

    var body: some View {
        let transition = placed.transition
        Section(title: "Transition") {
            LabeledRow(label: "Kind") {
                MenuField(value: transition.kind.title) {
                    ThreadModel.Transition.Kind.allCases.map { kind in
                        MenuEntry.item(kind.title, checked: kind == transition.kind) {
                            var changed = transition
                            changed.kind = kind
                            editor.updateTransition(changed)
                        }
                    }
                }
                .help("How one clip becomes the next")
            }
            LabeledRow(label: "Duration") {
                TimecodeField(value: transition.duration, rate: editor.rate, accepts: { $0 >= editor.rate.frameDuration }) {
                    var changed = transition
                    changed.duration = $0
                    editor.updateTransition(changed)
                }
                .help("How long it lasts, half before the cut and half after")
            }
            if transition.kind == .dipToColour {
                LabeledRow(label: "Colour") {
                    ColourField(color: RGBA(hex: transition.colour) ?? RGBA(0, 0, 0),
                                onChange: { picked in
                                    var changed = transition
                                    changed.colour = "#" + picked.hex6
                                    editor.updateTransition(changed)
                                },
                                onBegin: { editor.beginLive() }, onEnd: { editor.endLive() })
                        .help("The colour it dips to")
                }
            }
            if transition.kind == .wipe {
                VStack(alignment: .leading, spacing: Theme.space8) {
                    Text("Direction")
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkSecondary)
                    SegmentRow(selection: transition.direction, options: ThreadModel.Transition.Direction.allCases,
                               title: { $0.rawValue.capitalized }, icon: Self.icon) { direction in
                        var changed = transition
                        changed.direction = direction
                        editor.updateTransition(changed)
                    }
                    .frame(width: Theme.directionSegments)
                    .help("Left, Right, Up, Down: the way the wipe travels")
                }
                .padding(.vertical, Theme.space4)
            }
        }
    }

    static func icon(_ direction: ThreadModel.Transition.Direction) -> Icon {
        switch direction {
        case .left: .arrowLeft
        case .right: .arrowRight
        case .up: .arrowUp
        case .down: .arrowDown
        }
    }
}

// MARK: A marker

/// The selected marker: its name, typed, and its time.
private struct MarkerSection: View {
    let editor: EditorModel
    let marker: Marker
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        Section(title: "Marker") {
            LabeledRow(label: "Name") {
                TextField("", text: $name, prompt: Text("Marker").foregroundStyle(Theme.inkTertiary))
                    .textFieldStyle(.plain)
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkPrimary)
                    .liftedFieldText()
                    .focused($typing)
                    .onSubmit { editor.renameMarker(marker.id, to: name) }
                    .onChange(of: typing) { _, now in if !now { editor.renameMarker(marker.id, to: name) } }
                    .onAppear { name = marker.name }
                    .onChange(of: marker) { _, now in if !typing { name = now.name } }
                    .modifier(FieldInsets())
                    .frame(height: Theme.control)
                    .frame(maxWidth: .infinity)
                    .fieldGround()
                    .focusRing(typing)
            }
            Fact(label: "Time", value: Timecode.string(marker.time, rate: editor.rate))
            HStack(spacing: Theme.space8) {
                PanelButton(title: "Delete") { editor.deleteSelection() }
                    .help("Removes the marker (Delete)")
            }
            .padding(.top, Theme.space8)
        }
    }
}

// MARK: A file

private struct FileSection: View {
    let editor: EditorModel
    let asset: MediaAsset

    /// Nil when the file has none and none is coming.
    private var proxy: String? {
        switch ProxyLibrary.shared.state(of: asset) {
        case .none: nil
        case .waiting: "Waiting"
        case .making: "Making"
        case .ready: "Ready"
        case .failed: "Failed"
        }
    }

    var body: some View {
        let info = asset.info
        let missing = editor.missing.contains(asset.id)
        Section(title: asset.name) {
            Fact(label: "Kind", value: asset.kind.title)
            if info.duration != nil { Fact(label: "Length", value: MediaText.length(asset)) }
            if let w = info.pixelWidth, let h = info.pixelHeight { Fact(label: "Size", value: "\(w) × \(h)") }
            if let rate = info.frameRate { Fact(label: "Frame rate", value: "\(rate) fps") }
            if asset.kind == .video, let colour = info.colour {
                LabeledRow(label: "Colour") {
                    ColourBadge(range: colour.dynamicRange, detail: MediaText.colourDetail(colour))
                    Spacer(minLength: 0)
                }
            }
            if let codec = info.codec { Fact(label: "Codec", value: MediaText.codecName(codec)) }
            if info.hasSound { Fact(label: "Sound", value: MediaText.sound(info)) }
            Fact(label: "File", value: MediaText.place(asset, missing: missing), tint: missing ? Theme.inkDanger : Theme.inkPrimary)
            if let proxy { Fact(label: "Proxy", value: proxy, tint: proxy == "Failed" ? Theme.inkDanger : Theme.inkPrimary) }
            HStack(spacing: Theme.space8) {
                PanelButton(title: "Append") { editor.append([asset.id]) }
                    .help("Adds it to the end of the timeline (E)")
                if missing {
                    PanelButton(title: "Locate\u{2026}", disabled: editor.work != nil) { editor.locate(asset.id) }
                        .help("Choose the file, or a folder to look for it in")
                } else {
                    PanelButton(title: "Show in Finder") { editor.showInFinder([asset.id]) }
                }
            }
            .padding(.top, Theme.space8)
        }
    }
}

// MARK: The viewer

/// What the viewer reads: the same switch as Playback > Use Proxies, for
/// every project.
private struct ViewerSection: View {
    var body: some View {
        Section(title: "Viewer") {
            SegmentRow(selection: ProxyLibrary.shared.isOn, options: [false, true],
                       title: { $0 ? "Proxies" : "Originals" }) { on in
                ProxyLibrary.shared.isOn = on
            }
            .help("Originals: the viewer reads your files. Proxies: it reads small copies made in the background, which are quicker. Exports always use the originals.")
        }
    }
}

// MARK: The sequence

private struct SequenceSection: View {
    let editor: EditorModel

    private static let sizes: [(String, Int, Int)] = [
        ("4K UHD", 3840, 2160), ("HD 1080", 1920, 1080), ("HD 720", 1280, 720),
        ("Vertical 1080", 1080, 1920), ("Square 1080", 1080, 1080),
    ]
    private static let rates: [FrameRate] = [.film, .fps24, .fps25, .ntsc30, .fps30, .fps50, .ntsc60, .fps60]

    var body: some View {
        let format = editor.sequence.format
        Section(title: "Sequence") {
            LabeledRow(label: "Size") {
                MenuField(value: "\(format.width) × \(format.height)") {
                    Self.sizes.map { name, w, h in
                        .item("\(name)  \(w) × \(h)", checked: format.width == w && format.height == h) {
                            var f = format
                            f.width = w
                            f.height = h
                            editor.setFormat(f)
                        }
                    }
                }
            }
            LabeledRow(label: "Frame rate") {
                MenuField(value: "\(format.frameRate) fps") {
                    Self.rates.map { rate in
                        .item("\(rate) fps", checked: format.frameRate == rate) {
                            var f = format
                            f.frameRate = rate
                            editor.setFormat(f)
                        }
                    }
                }
            }
            LabeledRow(label: "Colour") {
                MenuField(value: format.dynamicRange.label) {
                    [DynamicRange.sdr, .hlg, .pq].map { range in
                        .item(range.label, checked: format.dynamicRange == range) {
                            var f = format
                            f.dynamicRange = range
                            editor.setFormat(f)
                        }
                    }
                }
                .help("SDR is Rec. 709. HDR is Rec. 2100, with HLG or PQ.")
            }
            Fact(label: "Length", value: Timecode.string(editor.sequenceEnd, rate: format.frameRate))
        }
    }
}

// MARK: The project

private struct ProjectSection: View {
    let editor: EditorModel

    var body: some View {
        Section(title: "Media files") {
            SegmentRow(selection: editor.project.settings.mediaFiles, options: [.leaveInPlace, .copyIntoProject],
                       title: { $0 == .leaveInPlace ? "Leave in place" : "Copy into project" }) { mode in
                editor.setMediaFiles(mode)
            }
            .disabled(editor.work != nil)
            .help("Leave in place: files stay where they are in the Finder. Copy into project: files are copied into the project's folder, in Video, Audio and Images.")
        }
    }
}

extension MediaKind {
    var title: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Picture"
        }
    }
}
