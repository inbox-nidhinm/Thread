import SwiftUI
import Theme

/// What the app has been, newest first, as Twine keeps its own. (A project's
/// earlier versions are something else: `VersionsPanel`.)
///
/// A build is a release: a stretch of work you would install and try, not one
/// change. Each lists what it added (`features`), what it mended (`fixes`) and
/// anything else worth knowing (`misc`, left out when empty). Work goes into the
/// top build's lists as it is done; a new build is put at the top of `builds`
/// only when the user says to cut one. The numbers count themselves off the
/// list, and `make-app.sh` reads the same count into the bundle's version, so
/// nothing else needs editing.
enum VersionHistory {
    /// How many pushes to GitHub the app has had, this one included: the
    /// repo's commit count once the commit that raises it is made. The first
    /// was v0.0.01, the 100th is v0.1.00.
    static let pushes = 40

    static var version: String { "\(builds.count)" }
    static var release: String { String(format: "v0.%d.%02d", pushes / 100, pushes % 100) }

    struct Build: Identifiable {
        let date: String
        let title: String
        var features: [String] = []
        var fixes: [String] = []
        var misc: [String] = []
        var id: String { title }

        /// The lists that have something in them, under their headings.
        var sections: [(heading: String, items: [String])] {
            [("Feature updates", features), ("Bug fixes", fixes), ("Misc", misc)]
                .filter { !$0.1.isEmpty }
        }
    }

    static func number(of build: Build) -> Int {
        guard let i = builds.firstIndex(where: { $0.id == build.id }) else { return 0 }
        return builds.count - i
    }

    static let builds: [Build] = [
        .init(date: "22 December 2026", title: "Settings", features: [
            "Settings, at the foot of Home's sidebar or with Command-comma: the projects folder, how long the Trash keeps projects, what a new project starts with, what the viewer reads, sound while scrubbing, where exports go, and the theme.",
            "New projects can start at a resolution, frame rate and colour of your choice, or match the first clip as before, and can copy their files in from the start.",
            "Exports can go straight into a folder, numbered when the name is taken, show themselves in the Finder and send a notification when they finish or fail.",
            "Light and dark: match the Mac, or keep to one. The panels can take a fine grain.",
            "Changing the projects folder leaves the projects you have where they are, and Home still lists them.",
            "Thread's logo stands before its name on Home.",
            "Version History, from Settings or the Thread menu: every build and what it changed.",
            "Project Settings, a card opened from the inspector's foot or with Option-Command-comma, in place of the options that filled the empty inspector.",
            "Sequence: resolution from a list or typed, frame rate and colour. A size you choose stays when the first clip goes in.",
            "Playback: the viewer can show fewer pictures a second, which is easier on the Mac, and proxies can be 540p, 720p or 1080p.",
            "Sound: a soft fade at both ends of every sound clip, so cuts do not click. In exports too.",
            "Media: where copied files, proxies and the cache are kept. Thumbnails and waveforms are now saved, so a project opens with them ready.",
            "Location: move a project to a Home folder, anywhere on the Mac or to another disk, with its copied media.",
            "Collapse All Tracks and Expand All Tracks in a track header's menu. A double click on a header collapses or expands that track.",
            "Transform and Crop in the inspector for picture clips: position, scale, rotation, opacity, flip and crop, in the viewer and in exports.",
            "The viewer shows the frame under the Blade's line, and a clip being moved as it reaches the playhead.",
            "The pointer across a video's thumbnail in the library scrubs it.",
        ], fixes: [
            "Scrubbing with sound on no longer freezes the app.",
            "A jump to a new place shows its picture sooner: about 40% in 4K H.264, three times as fast in 4K ProRes.",
            "Exports from 4K footage are much faster and no longer fill the Mac's memory.",
            "Up to 2 GB of video frames are given back when a project closes, is out of sight for half a minute, or another app has been in front for a minute.",
            "The timeline scrolls to three times the length of what is on it, no further.",
        ]),
        .init(date: "22 December 2026", title: "A tidier editor", features: [
            "The media library is as wide as the inspector, its list shows each file's picture, and its rows have more room between them.",
            "The project's name and its folder stand over the media library. A click on the name renames the project.",
            "The timeline's strip is Twine's: the play controls at its left end with Snapping beside them, the times in seconds, and the playhead's pill. The zoom buttons are gone.",
            "Track headers are as wide as the library, and the line between video and audio runs across them.",
            "Import is a small button at the library's foot, and the Tiles and List tabs are smaller.",
        ], fixes: [
            "Every tile and row in the library lights up under the pointer, never two at once.",
            "Portrait and very wide videos no longer stretch their tiles.",
            "Renaming an open project no longer freezes the app.",
        ]),
        .init(date: "22 December 2026", title: "Proxies and versions", features: [
            "Proxies: small copies made in the background, which the viewer can read in place of large files. Exports always use the originals.",
            "Files that go missing are noticed while Thread is open. Locate finds one, and the others that moved with it.",
            "A project's earlier versions are kept as you work, and at once with Command-S. Look at one in the viewer and timeline before restoring it.",
            "Projects save one second after your last change, never in the middle of a drag or while playing.",
        ], fixes: [
            "The viewer keeps the last whole picture while scrubbing, where it flashed black.",
        ]),
        .init(date: "22 December 2026", title: "Transitions and speed", features: [
            "Cross Dissolve, Dip to Colour and Wipe, on a cut or at a clip's lone edge, with the linked sound fading along.",
            "Speed as a percentage, with what follows moving along and the sound keeping its pitch. Reverse, and Freeze Frame with Option-F.",
        ]),
        .init(date: "22 December 2026", title: "Export", features: [
            "Export with Command-E, on Twine's export panel: H.264, HEVC or ProRes 422 HQ, at full size, 1080p or 720p.",
            "The whole sequence, a part of it or the selected clips, with a preview that plays the range.",
            "HDR sequences export as HDR in HEVC and ProRes, and are turned into SDR for H.264.",
            "Exports run in the background, so you can keep editing.",
        ]),
        .init(date: "22 December 2026", title: "Inserts and sound", features: [
            "W inserts the library's selection at the playhead and D overwrites there. Holding Command while dropping inserts too.",
            "Ripple Delete with Shift-Delete, and Close Gap on empty time.",
            "Pictures go on video tracks as 5 second stills.",
            "A clip's volume as a percentage, through the same limiter as Twine.",
            "Moving the playhead plays a snippet of the sound under it. Shift-S turns it off.",
        ]),
        .init(date: "22 December 2026", title: "Viewer and trims", features: [
            "A viewer that keeps frames in memory, so scrubbing backwards is as quick as forwards, and shows HDR.",
            "J, K and L play backwards, stop and play forwards, faster with each press. With K held, J and L step a frame.",
            "The Trim tool: ripple, roll, slip and slide. Holding Option on an edge makes J and L cuts.",
            "Markers: M adds one at the playhead, and they drag, snap and take a name.",
        ]),
        .init(date: "22 December 2026", title: "Home and the timeline", features: [
            "Home lists every project, with folders and a Trash of its own. Each open project is a tab.",
            "The timeline: video tracks over audio tracks, with a clip's picture and sound linked until you detach them. Select and Blade tools, snapping, and lock, hide, mute and solo for each track.",
            "Clips show filmstrips and waveforms, with their names under the pointer, and a track can be collapsed to a thin strip.",
            "The media library, as tiles or a list.",
        ], misc: [
            "The app icon is the designer's artwork.",
        ]),
        .init(date: "22 December 2026", title: "The foundation", features: [
            "Thread, a video editor started from Twine. It opens and saves projects, and imports video, sound and pictures.",
            "Files stay where they are in the Finder, or are copied into the project.",
            "HDR footage is told apart from SDR as it is imported.",
            "Every change is one undo step.",
        ]),
    ]
}

/// The builds on a card over Home, Twine's Version History: listed down the
/// left, the chosen one's notes beside them.
struct VersionHistoryCard: View {
    let dismiss: () -> Void

    /// The build whose notes show; the newest when the card opens.
    @State private var shown: String = VersionHistory.builds.first?.id ?? ""
    /// Held while the card is up, so the arrow keys and Escape reach it.
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { window in card(height: window.size.height * Theme.readingCardHeight) }
    }

    private func card(height: CGFloat) -> some View {
        ZStack {
            Theme.badge
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.space6) {
                        Text("Version History")
                            .font(ThemeFont.labelStrong)
                            .foregroundStyle(Theme.inkPrimary)
                        Text(VersionHistory.release)
                            .font(ThemeFont.caption)
                            .foregroundStyle(Theme.inkTertiary)
                    }
                    Spacer(minLength: 0)
                    IconButton(icon: .close, help: "Close (Esc)", action: dismiss)
                }
                .padding(.leading, Theme.dialogPad)
                .padding(.trailing, Theme.sheetCloseInset)
                .frame(height: Theme.sheetHeader)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }

                // The builds down the left, which stay put, and the chosen
                // one's notes on the right (the user's request, 12 December
                // 2026; every build's notes ran on in one column before).
                HStack(spacing: 0) {
                    sidebar
                    Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline)
                    notes
                }
            }
            .frame(width: Theme.readingSidebar + Theme.readingColumn, height: height)
            .floatingPanel(corner: Theme.radiusDialog)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onExitCommand(perform: dismiss)
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                step(press.key == .upArrow ? -1 : 1)
                return .handled
            }
        }
    }

    /// Every build, newest first: its number in a pill, then its name. On
    /// the card's own ground (the user's choice, 12 December 2026).
    private var sidebar: some View {
        ScrollView {
            VStack(spacing: Theme.homeSidebarGap) {
                ForEach(VersionHistory.builds) { build in
                    SheetSidebarRow(title: build.title, number: "\(VersionHistory.number(of: build))",
                                    isOn: build.id == shown) { shown = build.id }
                        .help("Build \(VersionHistory.number(of: build)), \(build.title), \(build.date)")
                        .accessibilityLabel("Build \(VersionHistory.number(of: build)), \(build.title)")
                }
            }
            .padding(Theme.homeSidebarInset)
        }
        .frame(width: Theme.readingSidebar)
    }

    /// The chosen build's notes, from its top whenever another is chosen.
    @ViewBuilder private var notes: some View {
        if let build = VersionHistory.builds.first(where: { $0.id == shown }) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.readingTitleGap) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.space8) {
                        Text(build.title)
                            .displayTitle(Theme.homeTitle)
                            .foregroundStyle(Theme.inkPrimary)
                        Spacer(minLength: 0)
                        Text("Build \(VersionHistory.number(of: build)) \u{00B7} \(build.date)")
                            .font(ThemeFont.caption)
                            .foregroundStyle(Theme.inkTertiary)
                    }
                    VStack(alignment: .leading, spacing: Theme.readingSectionGap) {
                        ForEach(build.sections, id: \.heading) { section in
                            VStack(alignment: .leading, spacing: Theme.readingItemGap) {
                                Text(section.heading)
                                    .font(ThemeFont.labelStrong)
                                    .foregroundStyle(Theme.inkPrimary)
                                ForEach(section.items, id: \.self) { change in
                                    HStack(alignment: .firstTextBaseline, spacing: Theme.space8) {
                                        Circle().fill(Theme.inkTertiary).frame(width: Theme.readingBullet, height: Theme.readingBullet)
                                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + Theme.readingBullet }
                                        Text(change)
                                            .font(ThemeFont.label)
                                            .lineSpacing(Theme.readingLineSpacing)
                                            .foregroundStyle(Theme.inkSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(Theme.dialogPad)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(build.id)
        }
    }

    /// The build above or below the one shown, by the arrow keys.
    private func step(_ by: Int) {
        let builds = VersionHistory.builds
        guard let i = builds.firstIndex(where: { $0.id == shown }) else { return }
        shown = builds[min(max(i + by, 0), builds.count - 1)].id
    }
}
