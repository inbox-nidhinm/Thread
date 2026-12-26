import SwiftUI
import Theme

/// What the app has been, newest first, as Twine keeps its own. (A project's
/// earlier versions are something else: `VersionsPanel`.)
///
/// A build is a release: a stretch of work you would install and try, not one
/// change. Each lists what it added (`features`), what it mended (`fixes`) and
/// anything else worth knowing (`misc`, left out when empty). Work goes into the
/// top build's lists as it is done; a new build is put at the top of `builds`
/// only when the user asks for a new build in so many words. The numbers count themselves off the
/// list, and `make-app.sh` reads the same count into the bundle's version, so
/// nothing else needs editing.
enum VersionHistory {
    /// How many pushes to GitHub the app has had, this one included: the
    /// repo's commit count once the commit that raises it is made. The first
    /// was v0.0.01, the 100th is v0.1.00.
    static let pushes = 88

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
        .init(date: "23 December 2026", title: "Stitching and AI apps", features: [
            "Comments over a stretch of time. With the Comment tool (C), drag along the timeline's ruler, and the comment covers what you dragged over. It shows on every frame of it, with a purple band on the ruler, and the list gives its start and end. The ends snap to clips and markers. Drag the playhead's pill to scrub as before.",
            "Colour fields are Twine's: a square of the colour that opens the picker, the hex, and the opacity beside it. The picker shows the project's colours, most used first, and a click takes one.",
            "Transitions have a place of their own under the media. Drag one onto a clip and it goes to the nearer end, or onto the cut there, and shows before you let go. Dropped where there is a transition already, it changes that one's kind and keeps its length. Media and Transitions both fold: click the name.",
            "A transition is a small blue pill along the top of its clips, so the cut under it can be seen and trimmed. The pointer over it shows its name.",
            "Import Media is on the media's right-click menu, on a file or beside one, in place of the button under them. Command-I still does it.",
            "Text, with the Text tool (T). Click the picture and type: the text is a clip on a track above, to move, trim, cut and fade like any other. The inspector has its font, weight, size, alignment and colour. Double-click a text, or press Return with it selected, to type into it again.",
            "Stitching: Thread and Twine work on one video together. Choose Stitch in Twine on a clip's right-click menu or in the Clip menu, and Twine opens a see-through project of the clip's size and length with the footage in it as a guide. What you make there shows on the track above the clip, and the clip stays as it is.",
            "Changes made in Twine show in Thread as they are saved, about a second after you make them. Open in Twine, on a Twine clip or in the media library, takes you back to one.",
            "Footage can become part of its graphics: remove its guide in Twine, and Thread hides the clip under them and dims it in the timeline. Its sound stays.",
            "Twine projects as clips. Import a .twine project as you would a video and put it on the timeline: it plays, trims, changes speed and exports, stays sharp at any size, and where Twine has a transparent background the tracks under it show through. Its sound is not played yet.",
            "Claude and other AI apps can work in your projects through MCP: import files, look through footage, cut, arrange, add transitions and export. Each thing they do is one undo step. Connect Claude Code from Settings, or turn it off there.",
            "Claude and other AI apps can stitch: they make the see-through Twine project over a clip themselves, and design it with Twine's own tools.",
            "Claude's mark shows beside a project's name while it is working on it.",
            "Comments, as in Twine. With the Comment tool (C), click the picture to leave a note on that frame, or drag to draw a line with it. A pin grows into its comment under the pointer; click it to edit, resolve or delete it. The inspector lists every comment while the tool is in hand, dots on the ruler mark the frames that have some, and Shift-C hides them. Comments are never in an export. Claude and other AI apps can read them, see what was drawn, do what they ask, resolve them and leave their own.",
            "Press F to watch the video on the whole screen, with a playback bar: play and pause, a frame back or on, the start and the end, and a seek bar to drag. The bar goes away after two seconds and comes back when you move the pointer. F or Escape goes back.",
            "Keyboard Shortcuts, in the Help menu or with Command-/, lists every shortcut in groups, as Twine's does. The up and down arrows go through the groups.",
            "Right-click menus show each command's shortcut on a key cap at the end of its row, a clip's menu included.",
            "Tooltips are Thread's own, as Twine's are: a small dark box with a pointer towards the control, half a second after the pointer comes onto it, and at once on the next control. A press, a key or a scroll puts it away. Each says only what the control is, in a word or two, with its shortcut; a control with its name beside it has none.",
            "An empty folder on Home shows Start a new project in it, by name, with Blank project and Start from footage in the middle of the page. Its title bar comes with its first project. All Projects does the same while there are none.",
            "Toggle app appearance, in the Command-K search, switches between light and dark.",
            "Times leave out the hours while the timeline is under an hour long: a minute and a half reads 01:30:00, in minutes, seconds and frames.",
            "Click the minutes, seconds or frames in a Duration field to change just that part. The length is always there to edit, never to type again from nothing.",
            "The Trim tool's key is X, as T is now Text.",
            "Every cursor is a fifth larger, as in Twine, and text fields, clip edges, the Blade and the timeline's top edge have Twine's cursors in place of the Mac's.",
        ], fixes: [
            "The fields of a transition and a marker in the inspector stand as far apart as every other section's.",
            "Sound on clips at another speed keeps to its picture. With the Mac busy, a sped-up or slowed clip could export with its sound up to a fifth of a second late.",
            "Return in a field saves what you typed and leaves the field, so the next key is a shortcut again.",
            "Exports are as bright as their footage. SDR exports came out a little lighter, most in the dark parts.",
            "Twine projects with video in them no longer leave their small pictures empty in the timeline and the media library.",
            "The Home and End keys work while playing.",
        ], misc: [
            "Thread's accent is purple. Every other colour is Twine's, the timeline's tracks and the colour picker's card included.",
        ]),
        .init(date: "22 December 2026", title: "The first build", features: [
            "Thread, a video editor started from Twine. It opens and saves projects, and imports video, sound and pictures. Files stay where they are in the Finder, or are copied into the project.",
            "Home lists every project, with folders and a Trash of its own. Each open project is a tab. The plus opens a new tab, where you start a blank project or one from footage, search your projects or pick a recent one.",
            "Search with Command-K, or the button at the right end of the tabs. In a project it finds every tool and command, and your files, clips and markers by name; type a time to go to it, or a value such as opacity 50, speed 200 or length 6s for the selected clips. On Home it finds projects and folders, with Tab for what you can do with a project.",
            "Every project shows its picture on Home and in a new tab: its first frame, or one you choose. Right-click the playhead (or anywhere on the ruler) and pick Use This Frame as Thumbnail; Use First Frame as Thumbnail puts it back.",
            "The timeline: video tracks over audio tracks, with a clip's picture and sound linked until you detach them. Select and Blade tools, snapping, and lock, hide, mute and solo for each track. Every change is one undo step.",
            "Clips show filmstrips and waveforms, with their names under the pointer.",
            "Tracks collapse to a thin strip, one with a double click on its header, or all from the header's menu.",
            "Drag a clip above the top video track, or a sound below the last audio track, and hold for half a second: a new track is made for it. Tracks above the first two go when nothing is left on them.",
            "The media library, as tiles with each file's picture. The pointer across a video's thumbnail scrubs it.",
            "The project's name and its folder stand over the media library. A click on the name renames the project.",
            "A viewer that keeps frames in memory, so scrubbing backwards is as quick as forwards, and shows HDR. It shows the frame under the Blade's line, and a clip being moved as it reaches the playhead.",
            "J, K and L play backwards, stop and play forwards, faster with each press. With K held, J and L step a frame.",
            "The Trim tool: ripple, roll, slip and slide. Holding Option on an edge makes J and L cuts.",
            "Markers: M adds one at the playhead, and they drag, snap and take a name.",
            "W inserts the library's selection at the playhead and D overwrites there. Holding Command while dropping inserts too.",
            "Ripple Delete with Shift-Delete, and Close Gap on empty time.",
            "Hold Option while dragging a clip to drag out a copy. Command-D puts a copy right after the clip, on the next track with room when there is none beside it, or on a new track.",
            "Pictures go on video tracks as 5 second stills.",
            "Transform and Crop in the inspector for picture clips: position, scale, rotation, opacity, flip and crop, in the viewer and in exports. Crop, Sound and Speed fold away under their names until you open them.",
            "Cross Dissolve, Dip to Colour and Wipe, on a cut or at a clip's lone edge, with the linked sound fading along.",
            "Speed as a percentage or as how long the clip should last, each setting the other, with what follows moving along and the sound keeping its pitch. Reverse, and Freeze Frame with Option-F.",
            "A clip's volume as a percentage, through the same limiter as Twine. A soft fade at both ends of every sound clip, so cuts do not click.",
            "Moving the playhead plays a snippet of the sound under it. Shift-S turns it off.",
            "Export from the top of the inspector or with Command-E, on Twine's export panel: H.264, HEVC or ProRes 422 HQ, at full size, 1080p or 720p, and the whole sequence, a part of it or the selected clips, with a preview that plays the range.",
            "HDR footage is told apart from SDR as it is imported. HDR sequences export as HDR in HEVC and ProRes, and are turned into SDR for H.264.",
            "Exports run in the background, so you can keep editing. They can go straight into a folder, numbered when the name is taken, show themselves in the Finder and send a notification when they finish or fail.",
            "Proxies: small copies at 540p, 720p or 1080p, made in the background, which the viewer can read in place of large files. Exports always use the originals.",
            "Files that go missing are noticed while Thread is open. Locate finds one, and the others that moved with it.",
            "A project's earlier versions are kept as you work, and at once with Command-S. Look at one in the viewer and timeline before restoring it.",
            "Projects save one second after your last change, never in the middle of a drag or while playing.",
            "Project Settings, a card opened from the top of the inspector or with Option-Command-comma: resolution from a list or typed, frame rate, colour, and how many pictures a second the viewer shows.",
            "Project Settings also choose where copied files, proxies and the cache are kept, and move a project to a Home folder, anywhere on the Mac or to another disk, with its copied media.",
            "Settings, at the foot of Home's sidebar or with Command-comma: the projects folder, how long the Trash keeps projects, what a new project starts with, what the viewer reads, sound while scrubbing, where exports go, and the theme.",
            "New projects can start at a resolution, frame rate and colour of your choice, or match the first clip, and can copy their files in from the start.",
            "Light and dark: match the Mac, or keep to one. The panels can take a fine grain.",
            "Version History, from Settings or the Thread menu.",
        ], fixes: [
            "Scrubbing with sound on no longer freezes the app.",
            "The viewer keeps the last whole picture while scrubbing, where it flashed black.",
            "A jump to a new place shows its picture sooner: about 40% in 4K H.264, three times as fast in 4K ProRes.",
            "Playing and scrubbing stay smooth with thousands of clips in view.",
            "Saving no longer makes the app pause after an edit.",
            "Cuts and undo are quicker in projects with thousands of clips, most of all with many of them selected.",
            "Photos play without dropping frames as they first appear, show at once while you scrub, and no longer fill the memory in a long slideshow.",
            "A photo that cannot be read no longer keeps the Mac busy.",
            "Exports from 4K footage are much faster and no longer fill the Mac's memory.",
            "Up to 2 GB of video frames are given back when a project closes, is out of sight for half a minute, or another app has been in front for a minute.",
            "Thumbnails and waveforms are saved, so a project opens with them ready.",
            "The timeline scrolls to three times the length of what is on it, no further.",
            "A clip dragged onto a locked track is no longer lost: it stays on its own track.",
            "Every tile and row in the library lights up under the pointer, never two at once.",
            "Portrait and very wide videos no longer stretch their tiles.",
            "Renaming an open project no longer freezes the app.",
            "Changing the projects folder leaves the projects you have where they are, and Home still lists them.",
            "Command-comma opens Thread's Settings from inside a project, where it opened Project Settings.",
        ], misc: [
            "The app icon is the designer's artwork.",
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
                        .tip("Build \(VersionHistory.number(of: build)), \(build.title), \(build.date)")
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
