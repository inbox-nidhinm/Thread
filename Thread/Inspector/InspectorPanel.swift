import SwiftUI
import Theme
import ThreadEditing
import ThreadModel

/// The right panel: what is selected. Clips on the timeline show what can be
/// changed about them, not facts (the user, 22 December 2026); a file in the
/// library shows what was read from it; with nothing selected, nothing. The
/// project's settings are on a card of their own (`ProjectSettingsCard`),
/// opened from the button at the head, beside Export.
struct InspectorPanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        if editor.versions != nil { VersionsPanel(editor: editor) } else {
            VStack(spacing: 0) {
                InspectorHead(editor: editor)
                PanelDivider()
                selected
            }
        }
    }

    private var selected: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // The Comment tool in hand lists the comments, as in Twine.
                if editor.tool == .comment { CommentsPanel(editor: editor) } else { switch shown {
                case .clips(let ids):
                    let clips = editor.sequence.clips(ids)
                    let pictures = editor.pictureClips(ids)
                    if !pictures.isEmpty {
                        TransformSection(editor: editor, clips: pictures)
                        PanelDivider()
                        CropSection(editor: editor, clips: pictures)
                    }
                    if let freeze = clips.first, clips.count == 1, freeze.isFreeze {
                        PanelDivider()
                        FreezeSection(editor: editor, clip: freeze)
                    } else {
                        let sound = editor.soundClips(ids)
                        if !sound.isEmpty {
                            if !pictures.isEmpty { PanelDivider() }
                            SoundSection(editor: editor, ids: ids, clips: sound)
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
                case .nothing: EmptyView()
                } }
            }
        }
        .environment(\.scrubbing, Scrubbing(begin: { _ in editor.beginLive() }, end: { editor.endLive() }))
    }

    private enum Shown {
        case clips(Set<UUID>)
        case transition(PlacedTransition)
        case marker(Marker)
        case file(MediaAsset)
        case nothing
    }

    private var shown: Shown {
        switch editor.focus {
        case .timeline:
            let ids = Set(editor.sequence.clips(editor.selection).map(\.id))
            if !ids.isEmpty { return .clips(ids) }
            if let id = editor.selectedTransition, let placed = editor.sequence.placedTransition(id) { return .transition(placed) }
            if let id = editor.selectedMarker, let marker = editor.sequence.markers.first(where: { $0.id == id }) { return .marker(marker) }
        case .library:
            if editor.selectedMedia.count == 1, let asset = editor.asset(editor.selectedMedia.first!) { return .file(asset) }
        }
        return .nothing
    }
}

/// The inspector's head, laid out as Twine's (the user, 23 December 2026):
/// Project Settings where Twine has its mode switch, and Export at the right,
/// both always in sight.
private struct InspectorHead: View {
    let editor: EditorModel

    var body: some View {
        HStack(spacing: Theme.space6) {
            PillButton(title: "Project Settings", kind: .outline, wide: true) { editor.openSettings() }
                .help("Project Settings (⌥⌘,)")
            HeadButton(title: "Export", disabled: editor.isMoving || editor.sequenceEnd <= .zero) { editor.openExport() }
                .help("Export (⌘E)")
        }
        .padding(.horizontal, Theme.panelPad)
        .padding(.vertical, Theme.space10)
    }
}

/// Rows of a section, under its name.
private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title)
            SectionRows(gap: 0, content: content)
        }
    }
}

/// A section that folds to its name: a click on the name opens or closes it.
/// Closed until opened (the user, 23 December 2026), it then stays open from
/// clip to clip while the project is open.
private struct FoldingSection<Content: View>: View {
    let editor: EditorModel
    let fold: EditorModel.Fold
    @ViewBuilder var content: () -> Content

    var body: some View {
        let isOpen = editor.openFolds.contains(fold)
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: fold.title, isOpen: isOpen) { editor.openFolds.formSymmetricDifference([fold]) }
                .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { SectionRows(gap: Theme.space8, content: content) }
        }
    }
}

private struct SectionRows<Content: View>: View {
    let gap: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: gap) { content() }
            .padding(.horizontal, Theme.panelPad)
            .padding(.bottom, Theme.panelPad)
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

/// How the selected picture clips sit in the frame (the user, 22 December
/// 2026, in place of the clip's facts): moved from the middle, sized, 100%
/// being fitted in the frame, turned, see-through and mirrored. A field with
/// several values reads Mixed, and `+10` typed in one changes each clip from
/// its own.
private struct TransformSection: View {
    let editor: EditorModel
    let clips: [Clip]

    private var ids: Set<UUID> { Set(clips.map(\.id)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HeaderRow(title: "Transform") {
                if clips.contains(where: { !$0.transform.isIdentity }) {
                    IconButton(icon: .undo, help: "Reset the transform and crop") {
                        editor.setTransform(ids, "Reset Transform") { $0 = ClipTransform() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: Theme.space8) {
                LabeledRow(label: "Position") {
                    TransformField(editor: editor, clips: clips, path: \.x, name: "Move", unit: "X")
                        .help("How far right of the middle, in the sequence's pixels")
                    TransformField(editor: editor, clips: clips, path: \.y, name: "Move", unit: "Y")
                        .help("How far below the middle, in the sequence's pixels")
                }
                LabeledRow(label: "Scale") {
                    TransformField(editor: editor, clips: clips, path: \.scale, name: "Change Scale", times: 100, suffix: "%",
                                   accepts: { ClipTransform.scales.contains($0) })
                        .help("100% fits the clip in the frame")
                }
                LabeledRow(label: "Rotation") {
                    TransformField(editor: editor, clips: clips, path: \.rotation, name: "Rotate", suffix: "°")
                        .help("Clockwise, about the clip's middle")
                }
                LabeledRow(label: "Opacity") {
                    TransformField(editor: editor, clips: clips, path: \.opacity, name: "Change Opacity", times: 100, suffix: "%",
                                   accepts: { (0...1).contains($0) })
                        .help("100% is solid; lower shows the tracks below")
                }
                LabeledRow(label: "Flip") {
                    flip(.flipHorizontal, "Flip left to right", clips.allSatisfy(\.transform.isFlippedHorizontally)) {
                        $0.setFlippedHorizontally($1)
                    }
                    flip(.flipVertical, "Flip top to bottom", clips.allSatisfy(\.transform.isFlippedVertically)) {
                        $0.setFlippedVertically($1)
                    }
                    Spacer(minLength: 0)
                }
            }
            .gridBody()
            .padding(.bottom, Theme.panelPad)
        }
    }

    /// Lit while every clip is mirrored; with some mirrored and some not, a
    /// click mirrors them all.
    private func flip(_ icon: Icon, _ help: String, _ on: Bool, _ set: @escaping (inout ClipTransform, Bool) -> Void) -> some View {
        BarButton(icon: icon, help: help, isOn: on, size: Theme.control, iconBox: Theme.iconRow, onFill: Theme.fillHighlight) {
            editor.setTransform(ids, "Flip") { set(&$0, !on) }
        }
    }
}

/// How much of the picture is cut away from each side.
private struct CropSection: View {
    let editor: EditorModel
    let clips: [Clip]

    var body: some View {
        FoldingSection(editor: editor, fold: .crop) {
            HStack(spacing: Theme.space8) {
                side(.sideLeft, \.cropLeft, against: \.cropRight, "left")
                side(.sideRight, \.cropRight, against: \.cropLeft, "right")
            }
            HStack(spacing: Theme.space8) {
                side(.sideTop, \.cropTop, against: \.cropBottom, "top")
                side(.sideBottom, \.cropBottom, against: \.cropTop, "bottom")
            }
        }
    }

    /// A side stops where the opposite one is, for every clip.
    private func side(_ icon: Icon, _ path: WritableKeyPath<ClipTransform, Double>, against other: KeyPath<ClipTransform, Double>,
                      _ name: String) -> some View {
        let room = 1 - (clips.map { $0.transform[keyPath: other] }.max() ?? 0)
        return TransformField(editor: editor, clips: clips, path: path, name: "Crop", icon: icon, times: 100, suffix: "%",
                              accepts: { $0 >= 0 && $0 <= room + 1e-9 })
            .help("Cut away from the \(name)")
    }
}

/// One number of the selected clips' transforms.
private struct TransformField: View {
    let editor: EditorModel
    let clips: [Clip]
    let path: WritableKeyPath<ClipTransform, Double>
    /// The undo step's name.
    let name: String
    var unit = ""
    var icon: Icon?
    /// How the number is shown: 100 for a share as a percentage.
    var times = 1.0
    var suffix = ""
    var accepts: (Double) -> Bool = { _ in true }

    var body: some View {
        let ids = Set(clips.map(\.id))
        let values = clips.map { $0.transform[keyPath: path] }
        UnitField(unit: unit, icon: icon, value: values[0] * times, decimals: 1, suffix: suffix, step: 1,
                  accepts: { accepts($0 / times) }, mixed: Set(values).count > 1,
                  commitEach: { change in
                      editor.setTransform(ids, name) { $0[keyPath: path] = change($0[keyPath: path] * times) / times }
                  }) { v in
            editor.setTransform(ids, name) { $0[keyPath: path] = v / times }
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
    /// The selection, which Detach Audio and Link act on.
    let ids: Set<UUID>
    /// Its sound.
    let clips: [Clip]

    var body: some View {
        let sounds = Set(clips.map(\.id))
        let linked = editor.sequence.hasLinks(ids)
        FoldingSection(editor: editor, fold: .sound) {
            LabeledRow(label: "Volume") {
                UnitField(value: (clips[0].volume * 100).rounded(), suffix: "%", step: 1,
                          accepts: { $0 >= 0 && $0 <= Clip.loudest * 100 },
                          mixed: Set(clips.map(\.volume)).count > 1) {
                    editor.setVolume(sounds, $0 / 100)
                }
                .help("How loud the sound is: 100% as the file has it, 0% silent, up to 200%")
            }
            if linked {
                PanelButton(title: "Detach Audio") { editor.detachAudio(ids) }
                    .help("Parts the picture from its sound, so each moves on its own (⌃⇧S)")
            } else if !editor.pictureClips(ids).isEmpty, !sounds.isDisjoint(with: ids) {
                PanelButton(title: "Link") { editor.link(ids) }
                    .help("Joins the selected clips, so they move together")
            }
        }
    }
}

// MARK: Speed

/// The selected clips' speed, length and direction: a percentage and a
/// duration, each setting the other (the user, 23 December 2026), and
/// Reverse. The duration is greyed while it only follows, and reads as set
/// once it is typed. Shown for clips of video or sound, under Sound.
private struct SpeedSection: View {
    let editor: EditorModel
    let clips: [Clip]

    /// The clips whose lengths are shown and typed: a picture answers for
    /// the sound linked to it, which may be longer or shorter.
    private var timed: [Clip] {
        let pictures = editor.pictureClips(Set(clips.map(\.id)))
        let own = Set(pictures.map(\.id)), links = Set(pictures.compactMap(\.linkID))
        return clips.filter { own.contains($0.id) || $0.linkID.map { !links.contains($0) } ?? true }
    }

    var body: some View {
        let ids = Set(clips.map(\.id))
        let speeds = Set(clips.map(\.speed))
        let reversed = clips.allSatisfy(\.isReversed)
        let timed = timed
        FoldingSection(editor: editor, fold: .speed) {
            LabeledRow(label: "Speed") {
                UnitField(value: (clips[0].speed.seconds * 100 * 10).rounded() / 10, decimals: 1, suffix: speeds.count > 1 ? "" : "%", step: 1,
                          accepts: { $0 >= 1 && $0 <= 1000 }, mixed: speeds.count > 1) {
                    editor.setSpeed(ids, Rational(Int64(($0 * 10).rounded()), 1000))
                }
                .help("How fast the clip plays. Slower makes it longer and pushes the clips after it later.")
            }
            LabeledRow(label: "Duration") {
                TimecodeField(value: timed[0].duration, rate: editor.rate, hours: editor.showsHours, isSet: timed.allSatisfy(\.hasTypedDuration),
                              mixed: Set(timed.map(\.duration)).count > 1,
                              accepts: { length in timed.allSatisfy { $0.speed(lasting: length) != nil } }) {
                    editor.setDuration(Set(timed.map(\.id)), $0)
                }
                .help("How long the clip lasts. Changing it changes the speed, and moves the clips after it.")
            }
            // Some reversed and some not reads Off; turning it on reverses
            // them all (settled 22 December 2026).
            ToggleRow(label: "Reverse", isOn: reversed) { editor.setReversed(ids, !reversed) }
                .help("Plays the clip backwards.")
        }
    }
}

/// A freeze frame: how long its still is held.
private struct FreezeSection: View {
    let editor: EditorModel
    let clip: Clip

    var body: some View {
        Section(title: "Freeze Frame") {
            LabeledRow(label: "Duration") {
                TimecodeField(value: clip.duration, rate: editor.rate, hours: editor.showsHours,
                              accepts: { $0 >= editor.rate.frameDuration }) {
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
                TimecodeField(value: transition.duration, rate: editor.rate, hours: editor.showsHours,
                              accepts: { $0 >= editor.rate.frameDuration }) {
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
                    .onSubmit(UnitField.returned)
                    .onChange(of: typing) { _, now in if !now { editor.renameMarker(marker.id, to: name) } }
                    .onAppear { name = marker.name }
                    .onChange(of: marker) { _, now in if !typing { name = now.name } }
                    .modifier(FieldInsets())
                    .frame(height: Theme.control)
                    .frame(maxWidth: .infinity)
                    .fieldGround()
                    .focusRing(typing)
            }
            Fact(label: "Time", value: editor.timecode(marker.time))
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
        switch ProxyLibrary.shared.state(of: asset, in: editor.proxyPlace) {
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

extension MediaKind {
    var title: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Picture"
        case .twine: "Twine project"
        }
    }
}
