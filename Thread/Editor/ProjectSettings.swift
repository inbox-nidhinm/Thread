import SwiftUI
import Theme
import ThreadModel

/// The project's settings, on a card over the window (the user, 22 December
/// 2026; they stood in the inspector while nothing was selected): the
/// sections down the left, the chosen one's options on the right. Opened
/// from the inspector's foot or File > Project Settings.
struct ProjectSettings: View {
    let editor: EditorModel

    enum Page: String, CaseIterable {
        case sequence = "Sequence", media = "Media", viewer = "Viewer", location = "Location"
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
                    case .media: MediaPage(editor: editor)
                    case .viewer: ViewerPage()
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
        ("4K UHD", 3840, 2160), ("HD 1080", 1920, 1080), ("HD 720", 1280, 720),
        ("Vertical 1080", 1080, 1920), ("Square 1080", 1080, 1080),
    ]
    private static let rates: [FrameRate] = [.film, .fps24, .fps25, .ntsc30, .fps30, .fps50, .ntsc60, .fps60]

    var body: some View {
        let format = editor.sequence.format
        Option(label: "Size") {
            MenuField(value: "\(format.width) × \(format.height)") {
                Self.sizes.map { name, w, h in
                    .item("\(name)  \(w) × \(h)", checked: format.width == w && format.height == h) {
                        change { $0.width = w; $0.height = h }
                    }
                }
            }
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
            .help("Leave in place: files stay where they are in the Finder. Copy into project: files are copied into the project's folder, in Video, Audio and Images.")
        }
    }
}

/// What the viewer reads: the same switch as Playback > Use Proxies, for
/// every project.
private struct ViewerPage: View {
    var body: some View {
        Option(label: "Reads") {
            SegmentRow(selection: ProxyLibrary.shared.isOn, options: [false, true],
                       title: { $0 ? "Proxies" : "Originals" }) { on in
                ProxyLibrary.shared.isOn = on
            }
            .help("For every project. Originals: the viewer reads your files. Proxies: it reads small copies made in the background, which are quicker. Exports always use the originals.")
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
