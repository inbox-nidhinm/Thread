import SwiftUI
import Theme
import ThreadMedia
import ThreadModel

/// The project's settings, on a card over the window (the user, 22 December
/// 2026; they stood in the inspector while nothing was selected): the
/// sections down the left, the chosen one's options on the right. Opened
/// from the inspector's foot or File > Project Settings.
struct ProjectSettingsCard: View {
    let editor: EditorModel

    enum Page: String, CaseIterable {
        case sequence = "Sequence", playback = "Playback", sound = "Sound", media = "Media", location = "Location"
    }

    @State private var page = Page.sequence

    var body: some View {
        SidebarSheet(title: "Project Settings", pages: Page.allCases.map(\.rawValue), shown: page.rawValue,
                     sidebar: Theme.projectSettingsSidebar, column: Theme.projectSettingsColumn, height: Theme.projectSettingsHeight,
                     show: { page = Page(rawValue: $0) ?? page }, dismiss: editor.closeSettings) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Theme.space8) {
                    switch page {
                    case .sequence: SequencePage(editor: editor)
                    case .playback: PlaybackPage(editor: editor)
                    case .sound: SoundPage(editor: editor)
                    case .media: MediaPage(editor: editor)
                    case .location: LocationPage(editor: editor)
                    }
                }
                Spacer(minLength: Theme.space8)
                // What the library's foot says, which the card dims.
                if let said = editor.work ?? editor.notice {
                    Text(said)
                        .font(ThemeFont.caption)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// An option: its name, then its control across the rest of the column.
private struct Option<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .frame(width: Theme.projectSettingsLabel, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Theme.panelRow)
    }
}

private struct SequencePage: View {
    let editor: EditorModel

    private static let sizes: [(String, Int, Int)] = [
        ("4K UHD", 3840, 2160), ("4K DCI", 4096, 2160), ("QHD 1440", 2560, 1440), ("HD 1080", 1920, 1080), ("HD 720", 1280, 720),
        ("Vertical 4K", 2160, 3840), ("Vertical 1080", 1080, 1920), ("Portrait 4:5", 1080, 1350), ("Square 1080", 1080, 1080),
    ]
    /// The smallest and largest side a sequence takes.
    private static let sides = 16.0...8192.0
    private static let rates: [FrameRate] = [.film, .fps24, .fps25, .ntsc30, .fps30, .fps50, .ntsc60, .fps60]

    var body: some View {
        let format = editor.sequence.format
        Option(label: "Resolution") {
            MenuField(value: Self.sizes.first { $0.1 == format.width && $0.2 == format.height }?.0 ?? "Custom") {
                Self.sizes.map { name, w, h in
                    .item("\(name)  \(w) × \(h)", checked: format.width == w && format.height == h) {
                        change { $0.width = w; $0.height = h }
                    }
                }
            }
        }
        Option(label: "Size") {
            HStack(spacing: Theme.space8) {
                UnitField(unit: "W", value: Double(format.width), step: 2, accepts: Self.sides.contains) { side in
                    change { $0.width = Self.even(side, from: $0.width) }
                }
                UnitField(unit: "H", value: Double(format.height), step: 2, accepts: Self.sides.contains) { side in
                    change { $0.height = Self.even(side, from: $0.height) }
                }
            }
            .environment(\.scrubbing, Scrubbing(begin: { _ in editor.beginLive() }, end: { editor.endLive() }))
            .help("In pixels, 16 to 8192, in even numbers as video needs")
        }
        Option(label: "Frame rate") {
            MenuField(value: "\(format.frameRate) fps") {
                Self.rates.map { rate in
                    .item("\(rate) fps", checked: format.frameRate == rate) { change { $0.frameRate = rate } }
                }
            }
        }
        Option(label: "Colour") {
            MenuField(value: format.dynamicRange.label) {
                [DynamicRange.sdr, .hlg, .pq].map { range in
                    .item(range.label, checked: format.dynamicRange == range) { change { $0.dynamicRange = range } }
                }
            }
            .help("SDR is Rec. 709. HDR is Rec. 2100, with HLG or PQ.")
        }
        Option(label: "Length") {
            Text(Timecode.string(editor.sequenceEnd, rate: format.frameRate))
                .font(ThemeFont.label)
                .monospacedDigit()
                .foregroundStyle(Theme.inkPrimary)
        }
    }

    /// The next even number the way the change went, so the arrow keys never
    /// stick at one.
    private static func even(_ side: Double, from old: Int) -> Int {
        let half = side / 2
        return Int(side < Double(old) ? half.rounded(.down) : half.rounded(.up)) * 2
    }

    private func change(_ edit: (inout SequenceFormat) -> Void) {
        var format = editor.sequence.format
        edit(&format)
        editor.setFormat(format)
    }
}

private struct MediaPage: View {
    let editor: EditorModel

    var body: some View {
        Option(label: "Files") {
            SegmentRow(selection: editor.project.settings.mediaFiles, options: [.leaveInPlace, .copyIntoProject],
                       title: { $0 == .leaveInPlace ? "Leave in place" : "Copy into project" }) { mode in
                editor.setMediaFiles(mode)
            }
            .disabled(editor.work != nil)
            .help("Leave in place: files stay where they are in the Finder. Copy into project: files are copied to the media location, in Video, Audio and Images.")
        }
        LocationOption(editor: editor, label: "Media location", kept: .media, isEnabled: editor.project.settings.mediaFiles == .copyIntoProject)
            .help(editor.project.settings.mediaFiles == .copyIntoProject
                  ? "Where copied media are kept. Changing it copies them to the new place; the earlier copies stay where they were."
                  : "Where copied media are kept, once Files is Copy into project")
        LocationOption(editor: editor, label: "Proxy location", kept: .proxies)
            .help("Where the small copies the viewer reads are kept. Changing it moves them.")
        LocationOption(editor: editor, label: "Cache location", kept: .cache)
            .help("Where thumbnails and waveforms are kept, so the project opens with them ready")
    }
}

/// Where a kind of file is kept: on this Mac, with the project, or in a
/// folder chosen for it.
private struct LocationOption: View {
    let editor: EditorModel
    let label: String
    let kept: EditorModel.Kept
    var isEnabled = true

    private var location: FileLocation { editor.project.settings[keyPath: kept.setting] }

    /// A chosen folder's name.
    private var chosen: String? {
        guard case .folder(let file) = location else { return nil }
        return (ProjectFolders.find(file)?.path ?? file.path as String).split(separator: "/").last.map(String.init)
    }

    private var isGone: Bool {
        guard case .folder(let file) = location else { return false }
        return ProjectFolders.find(file) == nil
    }

    var body: some View {
        Option(label: label) {
            MenuField(value: chosen.map { isGone ? "\($0), not found" : $0 } ?? (location == .project ? "Project folder" : "On this Mac"), entries: {
                var entries: [MenuEntry] = []
                if kept != .media {
                    entries.append(.item("On this Mac", checked: location == .standard) { editor.setLocation(kept, .standard) })
                }
                entries.append(.item("Project folder", checked: location == .project) { editor.setLocation(kept, .project) })
                if let chosen { entries.append(.item(chosen, checked: true) {}) }
                entries += [.separator, .item("Choose Folder\u{2026}") { editor.chooseLocation(kept) }]
                // The folder itself, or where it will be once there is
                // something to put in it.
                if let folder = editor.folder(of: kept) {
                    entries.append(.item("Show in Finder") {
                        let there = FileManager.default.fileExists(atPath: folder.path)
                        NSWorkspace.shared.activateFileViewerSelecting([there ? folder : folder.deletingLastPathComponent()])
                    })
                }
                return entries
            }, isEnabled: isEnabled && editor.work == nil)
        }
    }
}

/// A short fade at both ends of every sound clip.
private struct SoundPage: View {
    let editor: EditorModel

    /// In milliseconds.
    private static let lengths: [Int64] = [0, 5, 10, 20, 50, 100, 250, 500]
    private static func name(_ length: Int64) -> String { length == 0 ? "Off" : "\(length) ms" }

    var body: some View {
        let now = editor.sequence.softFade
        Option(label: "Soft fade") {
            MenuField(value: Self.name(Int64((now.seconds * 1000).rounded()))) {
                Self.lengths.map { length in
                    .item(Self.name(length), checked: now == Rational(length, 1000)) { editor.setSoftFade(Rational(length, 1000)) }
                }
            }
            .help("Every sound clip rises from silence at its start and falls to it at its end over this long, so cuts do not click. In exports too.")
        }
    }
}

/// How the viewer plays, and what it reads: the same switch as Playback >
/// Use Proxies, for every project.
private struct PlaybackPage: View {
    let editor: EditorModel

    private static let rates: [FrameRate] = [.fps50, .fps30, .fps25, .fps24, FrameRate(15), FrameRate(12)]

    var body: some View {
        Option(label: "Frame rate") {
            MenuField(value: editor.playbackRate.map { "\($0) fps" } ?? "Same as sequence") {
                [.item("Same as sequence", checked: editor.playbackRate == nil) { editor.setPlaybackRate(nil) }, .separator]
                    + Self.rates.filter { $0.perSecond < editor.rate.perSecond }.map { rate in
                        .item("\(rate) fps", checked: editor.playbackRate == rate) { editor.setPlaybackRate(rate) }
                    }
            }
            .help("How many pictures a second the viewer shows while playing. Fewer is easier on the Mac; speed and sound stay the same. Exports are not changed.")
        }
        Option(label: "Viewer reads") {
            SegmentRow(selection: ProxyLibrary.shared.isOn, options: [false, true],
                       title: { $0 ? "Proxies" : "Originals" }) { on in
                ProxyLibrary.shared.isOn = on
            }
            .help("For every project. Originals: the viewer reads your files. Proxies: it reads small copies made in the background, which are quicker. Exports always use the originals.")
        }
        Option(label: "Proxy resolution") {
            SegmentRow(selection: editor.project.settings.proxySize, options: ProxySize.allCases, title: \.label) { editor.setProxySize($0) }
                .help("How large proxies are: smaller is quicker and takes less room. Changing it makes them again.")
        }
    }
}

/// Where the project's folder is: in one of Home's folders, or anywhere
/// else on the Mac.
private struct LocationPage: View {
    let editor: EditorModel

    var body: some View {
        // Moves and renames read the place again.
        let _ = OpenProjects.shared.names
        if let file = editor.document?.fileURL {
            let container = Creations.container(of: file)
            let parent = container.deletingLastPathComponent().standardizedFileURL
            let library = HomeWindowController.shared.library
            let busy = editor.work != nil || editor.exports.isExporting
            Option(label: "Folder") {
                MenuField(value: editor.document?.folderName ?? "", entries: {
                    let home = Creations.folder.standardizedFileURL
                    var entries = [MenuEntry.item("All Projects", checked: parent.path == home.path) { editor.move(to: home) }]
                    if !library.folders.isEmpty { entries.append(.separator) }
                    return entries + library.folders.map { folder in
                        .item(folder.name, checked: parent.path == folder.url.path) { editor.move(to: folder.url) }
                    }
                }, isEnabled: !busy)
                .help("The folder it is in on Home")
            }
            Option(label: "Place") {
                Text((container.path as NSString).abbreviatingWithTildeInPath)
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(container.path)
            }
            HStack(spacing: Theme.space8) {
                PillButton(title: "Move To\u{2026}", disabled: busy, small: true) { editor.chooseWhereToMove() }
                    .help("Moves the project, its folder and its copied media anywhere on this Mac or another disk. Linked files stay where they are.")
                PillButton(title: "Show in Finder", small: true) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            .padding(.leading, Theme.projectSettingsLabel + Theme.space8)
        }
    }
}
