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
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch shown {
                case .clips(let ids):
                    ClipSection(editor: editor, ids: ids)
                    let sound = editor.soundClips(ids)
                    if !sound.isEmpty {
                        PanelDivider()
                        SoundSection(editor: editor, clips: sound)
                    }
                case .marker(let marker): MarkerSection(editor: editor, marker: marker)
                case .file(let asset): FileSection(editor: editor, asset: asset)
                case .sequence:
                    SequenceSection(editor: editor)
                    PanelDivider()
                    ProjectSection(editor: editor)
                }
            }
        }
        .environment(\.scrubbing, Scrubbing(begin: { _ in editor.beginLive() }, end: { editor.endLive() }))
    }

    private enum Shown {
        case clips(Set<UUID>)
        case marker(Marker)
        case file(MediaAsset)
        case sequence
    }

    private var shown: Shown {
        switch editor.focus {
        case .timeline:
            let ids = editor.selection.filter { editor.sequence.clip($0) != nil }
            if !ids.isEmpty { return .clips(ids) }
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

/// The selected clips' sound: its volume in decibels and its pan. Shown when
/// any selected clip has sound, linked or its own (Thread DS page 232:2).
private struct SoundSection: View {
    let editor: EditorModel
    let clips: [Clip]

    var body: some View {
        let ids = Set(clips.map(\.id))
        let volumes = Set(clips.map(\.volume)), pans = Set(clips.map(\.pan))
        Section(title: "Sound") {
            VStack(spacing: Theme.space12) {
                LabeledRow(label: "Volume") {
                    UnitField(value: clips[0].volume, decimals: 1, suffix: "dB", step: 0.1,
                              accepts: { $0 >= Clip.silent && $0 <= Clip.loudest }, mixed: volumes.count > 1,
                              word: Self.volumeWord, reads: Self.volumeNumber) {
                        editor.setSound(ids, volume: $0)
                    }
                    .help("The sound's level in decibels: 0 as the file has it, up to +12, down to silent")
                }
                LabeledRow(label: "Pan") {
                    UnitField(value: (clips[0].pan * 100).rounded(), step: 1,
                              accepts: { abs($0) <= 100 }, mixed: pans.count > 1,
                              word: Self.panWord, reads: Self.panNumber) {
                        editor.setSound(ids, pan: $0 / 100)
                    }
                    .help("Where the sound sits between the speakers: L100 left, C centre, R100 right. Type L or R and a number")
                }
            }
        }
    }

    /// One decimal always, with a true minus sign; silent reads minus
    /// infinity.
    static func volumeWord(_ v: Double) -> String? {
        if v <= Clip.silent { return "\u{2212}\u{221E}" }
        let shown = String(format: "%.1f", abs(v))
        return (v <= -0.05 ? "\u{2212}" : "") + shown
    }

    static func volumeNumber(_ typed: String) -> Double? {
        let t = typed.lowercased().replacingOccurrences(of: "\u{2212}", with: "-")
        if ["-inf", "-\u{221E}"].contains(t) { return Clip.silent }
        return t.hasPrefix("-") ? Double(t) : nil
    }

    static func panWord(_ v: Double) -> String? {
        let n = Int(v.rounded())
        return n == 0 ? "C" : n < 0 ? "L\(-n)" : "R\(n)"
    }

    static func panNumber(_ typed: String) -> Double? {
        let t = typed.uppercased()
        if t == "C" { return 0 }
        guard let side = t.first, side == "L" || side == "R", let n = Double(t.dropFirst()) else { return nil }
        return side == "L" ? -n : n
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
            HStack(spacing: Theme.space8) {
                PanelButton(title: "Append") { editor.append([asset.id]) }
                    .help("Adds it to the end of the timeline (E)")
                PanelButton(title: "Show in Finder", disabled: missing) { editor.showInFinder([asset.id]) }
            }
            .padding(.top, Theme.space8)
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
