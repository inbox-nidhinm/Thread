import SwiftUI
import Theme

/// Thread's own shortcuts, grouped by where they work, on Twine's card over
/// the window (Help > Keyboard Shortcuts, ⌘/; the user, 23 December 2026).
/// Only the app's: Copy, Paste, Undo and the like work as everywhere on the
/// Mac and are left out. Written by hand: when a shortcut is added or
/// changed, change it here too.
struct ShortcutsCard: View {
    let dismiss: () -> Void

    /// The group whose shortcuts show; the first when the card opens.
    @State private var shown = ShortcutsCard.groups.first?.title ?? ""

    var body: some View {
        SidebarSheet(title: "Keyboard Shortcuts", pages: Self.groups.map(\.title), shown: shown,
                     sidebar: Theme.readingSidebar, column: Theme.shortcutsColumn, height: Theme.shortcutsHeight,
                     inset: 0, show: { shown = $0 }, dismiss: dismiss) {
            if let group = Self.groups.first(where: { $0.title == shown }) {
                ScrollView {
                    ShortcutGroupView(group: group)
                        .padding(Theme.dialogPad)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(group.title)
            }
        }
    }

    // MARK: The list

    struct Shortcut {
        let keys: [String]
        let what: String
    }

    struct Group {
        let title: String
        let items: [Shortcut]
    }

    private static func s(_ what: String, _ keys: String...) -> Shortcut { Shortcut(keys: keys, what: what) }

    /// Every group, in the order the sidebar lists them. A word that starts
    /// small is something the mouse does, and has no cap.
    static let groups: [Group] = [
        Group(title: "Tools", items: [
            s("Select", "V"),
            s("Trim", "X"),
            s("Blade", "B"),
            s("Text", "T"),
            s("Type into the selected text", "↩"),
            s("Comment", "C"),
            s("Put the Comment tool away", "Esc"),
            s("Snapping", "N"),
        ]),
        Group(title: "Playback", items: [
            s("Play or pause", "Space"),
            s("Play backwards, stop, forwards", "J", "K", "L"),
            s("Faster, with each press", "J", "L"),
            s("Frame back, forward, with K held", "J", "L"),
            s("Frame back, forward", "←", "→"),
            s("Ten frames", "⇧←", "⇧→"),
            s("Previous, next edit", "↑", "↓"),
            s("Start, end", "Home", "End"),
            s("Full-screen preview", "F"),
            s("Leave it", "F", "Esc"),
            s("Scrub sound", "⇧S"),
        ]),
        Group(title: "Timeline", items: [
            s("Add or take away a clip", "⌘", "click"),
            s("Select all, none", "⌘A", "⇧⌘A"),
            s("Split at the playhead", "⌘B"),
            s("Duplicate", "⌘D"),
            s("Duplicate as you drag", "⌥", "drag"),
            s("Delete", "⌫"),
            s("Delete and close the gap", "⇧⌫"),
            s("Add a transition", "⌘T"),
            s("Freeze frame", "⌥F"),
            s("Detach audio, link", "⌃⇧S", "⌘L"),
            s("Collapse a track, by its header", "double-click"),
        ]),
        Group(title: "Trimming", items: [
            s("Trim picture or sound alone", "⌥", "drag end"),
            s("Ripple, with the Trim tool", "drag end"),
            s("Roll, with the Trim tool", "drag cut"),
            s("Slip, with the Trim tool", "drag clip"),
            s("Slide, with the Trim tool", "⌥", "drag clip"),
        ]),
        Group(title: "Media", items: [
            s("Import", "⌘I"),
            s("Insert at the playhead", "W"),
            s("Overwrite at the playhead", "D"),
            s("Add to the timeline's end", "E"),
            s("Insert as you drop", "⌘", "drop"),
            s("Add or take away a file", "⌘", "click"),
        ]),
        Group(title: "Markers", items: [
            s("Add a marker", "M"),
            s("Next, previous", "⇧M", "⇧⌘M"),
            s("Delete the picked marker", "⌫"),
        ]),
        Group(title: "Comments", items: [
            s("Leave a comment, with a line", "C", "click", "drag"),
            s("Post it", "Return"),
            s("Close a comment", "Esc"),
            s("Hide comments, show them", "⇧C"),
        ]),
        Group(title: "Numbers", items: [
            s("Step a number, by more", "↑↓", "⇧↑↓"),
            s("Drag across a number", "drag"),
            s("Sums, and changes to a number", "100+20", "*2"),
            s("Ten times, a tenth as fast", "⇧", "⌥"),
        ]),
        Group(title: "View", items: [
            s("Search", "⌘K"),
            s("Zoom in, out", "⌘=", "⌘-"),
            s("Zoom in, out, one key", "=", "-"),
            s("Zoom at the pointer", "pinch", "⌥ scroll"),
            s("Zoom to fit", "⇧Z"),
            s("Hide media library, inspector", "⌥⌘1", "⌥⌘2"),
            s("Full screen", "⌃⌘F"),
            s("Keyboard shortcuts", "⌘/"),
        ]),
        Group(title: "Project", items: [
            s("New project, open", "⌘N", "⌘O"),
            s("Export", "⌘E"),
            s("Save a version", "⌘S"),
            s("Version history", "⌥⌘S"),
            s("Project settings", "⌥⌘,"),
            s("Show in Finder", "⌥⌘R"),
            s("Settings", "⌘,"),
        ]),
        Group(title: "Tabs", items: [
            s("New tab", "⌥⌘T"),
            s("Close the tab", "⌘W"),
            s("Home", "⌘1"),
            s("A project by its place, the last", "⌘2…8", "⌘9"),
            s("Next tab, previous", "⌃Tab", "⌃⇧Tab"),
        ]),
    ]
}

private struct ShortcutGroupView: View {
    let group: ShortcutsCard.Group

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space10) {
            Text(group.title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkPrimary)
                .padding(.bottom, Theme.space2)
            ForEach(group.items, id: \.what) { item in
                HStack(spacing: Theme.space6) {
                    Text(item.what)
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: Theme.space4)
                    ForEach(item.keys, id: \.self) { key in KeyCap(key) }
                }
            }
        }
    }
}
