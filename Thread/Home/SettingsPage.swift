import SwiftUI
import AppKit
import Theme
import ThreadModel

/// Everything the app keeps outside a project, in the shelf's place, as Twine's Settings
/// (the user, 22 December 2026). Each
/// kind of setting is a section under its name, its rows an icon, a name
/// and the control, parted by dashed lines. The sections stand in three
/// columns when the window has room and two when not, with hairlines
/// between them as the shortcuts card has: one down between columns, from
/// the title's line to the foot's, and one across between sections, the
/// whole width of its column, so the lines meet. At the foot is the
/// version, which is read rather than set. Every change is kept at once
/// (`AppSettings`); there is nothing to apply. Explanations are for VoiceOver only.
struct SettingsPage: View {
    @Bindable var library: Library
    let margin: CGFloat
    let titleBlock: CGFloat

    @Bindable private var settings = AppSettings.shared
    /// Read again after the projects folder is changed.
    @State private var projectsFolder = Creations.folder
    /// The user went to System Settings to allow notifications: Notify when
    /// done goes on when they come back having done so.
    @State private var awaitsNotices = false
    /// The command for Claude Code was copied a moment ago.
    @State private var copiedCommand = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .displayTitle(Theme.homeTitle)
                .foregroundStyle(Theme.inkPrimary)
                .padding(.leading, margin)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: titleBlock)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())

            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)

            GeometryReader { room in
                let columns = Self.columns(in: room.size.width, margin: margin)
                ScrollView {
                    HStack(alignment: .top, spacing: Theme.hairline) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(column.enumerated()), id: \.element) { index, section in
                                    if index > 0 { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }
                                    view(for: section)
                                        .padding(.horizontal, margin)
                                        .padding(.top, Theme.settingsSectionPad)
                                        .padding(.bottom, Theme.settingsSectionPad - Self.rowInset)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                // The lines between columns stand behind the list, not in
                // it, so they reach the foot however short the columns are.
                .background {
                    HStack(spacing: 0) {
                        ForEach(columns.indices, id: \.self) { place in
                            if place > 0 { Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline) }
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }

            // Not a setting: nothing here changes what the app does, so it
            // sits apart, at the foot, in a strip as tall as the sidebar's
            // Settings row with its gaps, so the two lines over them meet.
            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)
            HStack(spacing: Theme.columnGap) {
                PanelButton(title: "Version History") { library.showsVersionHistory = true }
                    .frame(width: Theme.settingsButton)
                Text("Build \(VersionHistory.version) · \(VersionHistory.release)")
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
            }
            .padding(.horizontal, margin)
            .frame(height: Theme.homeFoot)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Sections

    private enum Section: Hashable {
        case projects, newProjects, playback, export, appearance, agents
    }

    /// Which sections stand in which column: three columns when each has
    /// `Theme.settingsColumnMin` for its rows, else two. Set by hand, as
    /// the shortcuts card's are, so the columns come out about as tall.
    private static func columns(in width: CGFloat, margin: CGFloat) -> [[Section]] {
        width >= (Theme.settingsColumnMin + margin * 2) * 3 + Theme.hairline * 2
            ? [[.projects, .appearance], [.newProjects, .playback], [.export, .agents]]
            : [[.projects, .newProjects, .agents], [.playback, .export, .appearance]]
    }

    @ViewBuilder
    private func view(for section: Section) -> some View {
        switch section {
        case .projects: projects
        case .newProjects: newProjects
        case .playback: playback
        case .appearance: appearance
        case .export: export
        case .agents: agents
        }
    }

    private var projects: some View {
        section("Projects") {
            folderRow(.folder, "Projects folder", projectsFolder,
                      help: "Where Thread keeps your projects. Projects already made stay where they are.") {
                Creations.chooseFolder(for: MainWindow.window) { chosen in
                    library.keepProjects(in: chosen)
                    projectsFolder = Creations.folder
                }
            }
            dashes
            row(.trash, "Keep in Trash",
                help: "How long a project stays in Thread\u{2019}s Trash before it is deleted for good") {
                MenuField(value: Self.trashTitle(settings.trashDays), entries: {
                    AppSettings.trashDayChoices.map { days in
                        .item(Self.trashTitle(days), checked: settings.trashDays == days) {
                            settings.trashDays = days
                            library.refresh()
                        }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
        }
    }

    private static func trashTitle(_ days: Int) -> String { days == 0 ? "Forever" : "\(days) days" }

    private var newProjects: some View {
        section("New projects") {
            row(.frame, "Resolution", help: "The size a new project starts at, or that of the first clip placed in it") {
                MenuField(value: settings.newFormat.map(FormatChoices.name(of:)) ?? "Match first clip", entries: {
                    [.item("Match first clip", checked: settings.newFormat == nil) { settings.newFormat = nil }, .separator]
                        + FormatChoices.sizes.map { size in
                            .item("\(size.name)  \(size.width) × \(size.height)",
                                  checked: settings.newFormat?.width == size.width && settings.newFormat?.height == size.height) {
                                var format = settings.newFormat ?? SequenceFormat()
                                format.width = size.width
                                format.height = size.height
                                settings.newFormat = format
                            }
                        }
                })
                .frame(width: Theme.settingsControl)
            }
            // With the first clip's size come its frame rate and colour.
            if let format = settings.newFormat {
                dashes
                row(.frameRate, "Frame rate", help: "The frame rate a new project starts at") {
                    MenuField(value: "\(format.frameRate) fps", entries: {
                        FormatChoices.rates.map { rate in
                            .item("\(rate) fps", checked: rate == format.frameRate) { settings.newFormat?.frameRate = rate }
                        }
                    })
                    .frame(width: Theme.settingsControl)
                }
                dashes
                row(.color, "Colour", help: "SDR is Rec. 709. HDR is Rec. 2100, with HLG or PQ.") {
                    MenuField(value: format.dynamicRange.label, entries: {
                        FormatChoices.ranges.map { range in
                            .item(range.label, checked: range == format.dynamicRange) { settings.newFormat?.dynamicRange = range }
                        }
                    })
                    .frame(width: Theme.settingsControl)
                }
            }
            dashes
            row(.fileImport, "Files", help: "Leave in place: files stay where they are in the Finder. Copy into project: files are copied into the project\u{2019}s folder.") {
                MenuField(value: Self.filesTitle(settings.newMediaFiles), entries: {
                    [MediaFilesMode.leaveInPlace, .copyIntoProject].map { mode in
                        .item(Self.filesTitle(mode), checked: mode == settings.newMediaFiles) { settings.newMediaFiles = mode }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
        }
    }

    private static func filesTitle(_ mode: MediaFilesMode) -> String {
        mode == .leaveInPlace ? "Leave in place" : "Copy into project"
    }

    private var playback: some View {
        section("Playback") {
            row(.video, "Viewer reads", help: "Originals: the viewer reads your files. Proxies: it reads small copies made in the background, which are quicker. Exports always use the originals.") {
                MenuField(value: ProxyLibrary.shared.isOn ? "Proxies" : "Originals", entries: {
                    [.item("Originals", checked: !ProxyLibrary.shared.isOn) { ProxyLibrary.shared.isOn = false },
                     .item("Proxies", checked: ProxyLibrary.shared.isOn) { ProxyLibrary.shared.isOn = true }]
                })
                .frame(width: Theme.settingsControl)
            }
            dashes
            toggle(settings.scrubsSound ? .speaker : .speakerOff, "Sound while scrubbing", isOn: settings.scrubsSound,
                   help: "Moving the playhead plays a short snippet of the sound under it") {
                settings.scrubsSound.toggle()
            }
        }
    }

    private var appearance: some View {
        section("Appearance") {
            row(.opacity, "Theme", help: "Light or dark, or whichever the Mac is set to") {
                MenuField(value: settings.appearance.title, entries: {
                    AppSettings.Appearance.allCases.map { choice in
                        .item(choice.title, checked: settings.appearance == choice) { settings.appearance = choice }
                    }
                })
                .frame(width: Theme.settingsControl)
            }
            dashes
            toggle(.layerBlur, "Grain", isOn: settings.showsGrain,
                   help: "A fine speckle over the panels and round the viewer, as on paper. Off, every surface is flat.") {
                settings.showsGrain.toggle()
            }
        }
    }

    private var export: some View {
        section("Export") {
            row(.export, "Save exports", help: "Ask where each export goes, or put every one in a folder") {
                MenuField(value: settings.exportFolder == nil ? "Ask Each Time" : "In a Folder", entries: {
                    [
                        .item("Ask Each Time", checked: settings.exportFolder == nil) { settings.exportFolder = nil },
                        .item("In a Folder…", checked: settings.exportFolder != nil) { chooseExportFolder() },
                    ]
                })
                .frame(width: Theme.settingsControl)
            }
            if let folder = settings.exportFolder {
                dashes
                folderRow(.folder, "Export folder", folder,
                          help: "Exports go here, numbered when a file of the same name is there already",
                          change: chooseExportFolder)
            }
            dashes
            toggle(.eye, "Show in Finder when done", isOn: settings.revealsExports,
                   help: "Each finished export is shown in the Finder") {
                settings.revealsExports.toggle()
            }
            dashes
            toggle(.check, "Notify when done", isOn: settings.notifiesExports,
                   help: "A notification from macOS when an export finishes or fails. Click it to show the file in the Finder.") {
                notifyExports(!settings.notifiesExports)
            }
        }
        // Switched off in System Settings since, the switch says so.
        .task {
            if settings.notifiesExports, await ExportNotice.isRefused() { settings.notifiesExports = false }
        }
        // Back from System Settings with notifications allowed there, the
        // switch that sent the user off goes on by itself.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard awaitsNotices else { return }
            Task {
                guard await ExportNotice.isAllowed() else { return }
                awaitsNotices = false
                settings.notifiesExports = true
            }
        }
    }

    private var agents: some View {
        section("AI apps") {
            toggle(.mcp, "Let AI apps use Thread", isOn: settings.allowsAgents,
                   help: "Claude and other apps that speak MCP can read and edit your projects, look at their frames and export them. Every change they make undoes like your own.") {
                settings.allowsAgents.toggle()
            }
            dashes
            row(.claude, "Claude Code", help: "Copies the command that adds Thread to Claude Code. Run it once in a terminal.") {
                PanelButton(title: copiedCommand ? "Copied" : "Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AgentCommand.claude, forType: .string)
                    copiedCommand = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedCommand = false }
                }
                .frame(width: Theme.settingsButton)
            }
        }
    }

    /// Turning it on asks macOS, which asks the user the first time. When
    /// macOS refuses, the switch goes back and a sheet offers to open
    /// System Settings at Thread's notifications, where one switch allows
    /// them (a note at the top of the window was too easy to miss).
    private func notifyExports(_ on: Bool) {
        settings.notifiesExports = on
        awaitsNotices = false
        guard on else { return }
        Task {
            guard await !ExportNotice.allow() else { return }
            settings.notifiesExports = false
            Dialog.ask("Thread is not allowed to send notifications.",
                       "Turn on Allow notifications for Thread in System Settings.", [
                .init(title: "Cancel", isCancel: true) {},
                .init(title: "Open System Settings", kind: .primary, isDefault: true) {
                    awaitsNotices = true
                    ExportNotice.openSystemSettings()
                },
            ])
        }
    }

    // MARK: Pieces

    /// A kind of setting: its name over its rows, with no ground or edge
    /// of its own. The hairlines round it are the page's.
    private func section<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            Text(title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkSecondary)
            VStack(alignment: .leading, spacing: 0) { rows() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The dashed line between two rows of a section.
    private var dashes: some View {
        Line()
            .stroke(Theme.borderHairline, style: StrokeStyle(lineWidth: Theme.hairline, dash: Theme.settingsDash))
            .frame(height: Theme.hairline)
    }

    /// An icon on its tile, a name, and the control at the right. The
    /// explanation is read by VoiceOver and shown nowhere.
    private func row<Control: View>(_ icon: Icon, _ label: String, help: String,
                                    @ViewBuilder _ control: () -> Control) -> some View {
        row(tile: AnyView(IconView(icon, size: Theme.settingsTileIcon)), label, help: help, control)
    }

    private func row<Control: View>(tile: AnyView, _ label: String, help: String,
                                    @ViewBuilder _ control: () -> Control) -> some View {
        HStack(spacing: Theme.panelPad) {
            Self.tile(tile)
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.columnGap)
            control()
        }
        .frame(height: Theme.settingsRow)
        .accessibilityHint(help)
    }

    private func toggle(_ icon: Icon, _ label: String, isOn: Bool, help: String,
                        _ action: @escaping () -> Void) -> some View {
        row(icon, label, help: help) { PillToggle(isOn: isOn, label: label, toggle: action) }
    }

    /// A folder's row: its name, then the path, with Change… and Show in
    /// Finder under it.
    private func folderRow(_ icon: Icon, _ label: String, _ folder: URL, help: String,
                           change: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Theme.columnGap) {
            row(icon, label, help: help) { EmptyView() }
            Text(Self.short(folder))
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Theme.space8)
                .frame(maxWidth: .infinity, minHeight: Theme.control, alignment: .leading)
                .fieldGround()
                .tip(folder.standardizedFileURL.path)
            HStack(spacing: Theme.columnGap) {
                PanelButton(title: "Change…", action: change)
                PanelButton(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            }
        }
        .padding(.bottom, Self.rowInset)
    }

    /// The room a row leaves above and below its tile.
    private static let rowInset = (Theme.settingsRow - Theme.settingsTile) / 2

    /// The rounded square an icon sits on at a row's left.
    private static func tile(_ content: AnyView) -> some View {
        content
            .foregroundStyle(Theme.inkSecondary)
            .frame(width: Theme.settingsTile, height: Theme.settingsTile)
            .background(RoundedRectangle(cornerRadius: Theme.radiusWell).fill(Theme.fillHighlight))
    }

    private func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where should exports go?"
        if let folder = settings.exportFolder { panel.directoryURL = folder }
        panel.beginSheetModal(for: MainWindow.window) { response in
            guard response == .OK, let url = panel.url else { return }
            settings.exportFolder = url
        }
    }

    /// The home folder as ~, as the Finder's path bar reads.
    private static func short(_ url: URL) -> String {
        let path = url.standardizedFileURL.path, home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

}

/// A level line across its frame, for dashing.
private nonisolated struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
