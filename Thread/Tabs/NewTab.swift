import SwiftUI
import AppKit
import Theme

/// The New project tab, Twine's (the user, 23 December 2026): what the tab
/// bar's plus button opens. It makes no file by itself. Its page offers a
/// blank project or one started from footage, where Twine has a template,
/// and under them a search field and the projects opened lately; whichever
/// is picked opens in this tab's place.
///
/// Like Home and a project's editor it keeps its views and is put in the
/// window while its tab shows (`OpenProjects`). It shares Home's library,
/// for the projects.
@MainActor
final class NewTabController: NSResponder {
    static let shared = NewTabController()

    let menus = MenuHost()
    private var library: Library { HomeWindowController.shared.library }

    var content: NSView {
        if let made { return made }
        let view = NSHostingView(rootView: NewTabView(library: library).environment(menus))
        made = view
        return view
    }
    private var made: NSView?

    /// The tab has come into the window: the list is read again.
    func didShow() {
        library.refresh()
    }

    /// Another tab takes the window: menus and the search card close.
    func setAside() {
        menus.dismiss()
        library.search = nil
    }

    /// The ⌘K search card, as on Home.
    @objc func showSearch(_ sender: Any?) {
        guard library.search == nil else {
            library.search = nil
            MainWindow.window.makeFirstResponder(nil)
            return
        }
        menus.dismiss()
        library.search = library.searchSource()
    }

    /// The tab has gone: the next one starts afresh, its search empty and
    /// its list at the top (Twine keeps the last search).
    func closed() {
        made = nil
    }

    /// File > Close Tab (Command-W).
    @objc func closeTab(_ sender: Any?) { OpenProjects.shared.closeNewTab() }
}

struct NewTabView: View {
    @Bindable var library: Library

    @State private var query = ""
    @State private var hovered: URL?

    /// How many recent projects show with nothing typed.
    private let recentCount = 8

    var body: some View {
        VStack(spacing: 0) {
            TabBar()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("New project")
                        .displayTitle(24)
                        .foregroundStyle(Theme.inkPrimary)
                        .padding(.bottom, Theme.space20)

                    HStack(spacing: Theme.space12) {
                        OptionTile(title: "Blank project", icon: .plus) {
                            (NSDocumentController.shared as? DocumentController)?.createAndOpenProject(in: nil)
                        }
                        OptionTile(title: "Start from footage", icon: .fileImport) {
                            (NSDocumentController.shared as? DocumentController)?.startFromFootage(in: nil)
                        }
                    }
                    .padding(.bottom, Theme.space20)

                    searchField
                        .padding(.bottom, Theme.space16)

                    Text(searching ? "Projects" : "Recent")
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkTertiary)
                        .padding(.horizontal, Theme.space8)
                        .padding(.bottom, Theme.space4)

                    let found = projects
                    if found.isEmpty {
                        Text(searching ? "No project has that name" : "No projects yet")
                            .font(ThemeFont.label)
                            .foregroundStyle(Theme.inkTertiary)
                            .padding(.horizontal, Theme.space8)
                            .frame(height: Theme.listRow)
                    }
                    ForEach(found) { item in row(item) }
                }
                .frame(width: Theme.newTabColumn, alignment: .leading)
                .padding(.top, Theme.newTabTop)
                .padding(.bottom, Theme.space20)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.surfaceGround.grained())
            .background(CursorArea())
            .overlay(alignment: .top) {
                if let text = library.notice {
                    NoticeCard(notice: Notice(text: text, state: .note)) { library.say(nil) }
                        .padding(Theme.floatInset)
                        .transition(.opacity)
                }
            }
        }
        .overlay {
            if let search = library.search {
                SearchCard(source: search) { [library] in
                    library.search = nil
                    MainWindow.window.makeFirstResponder(nil)
                }
                .id(search.id)
                .transition(.opacity)
            }
        }
        .overlay { MenuLayer() }
        .overlay { DialogLayer() }
        .animation(.easeOut(duration: 0.12), value: library.search != nil)
        .ignoresSafeArea()
        .tint(Theme.fillAccent)
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// With nothing typed, the projects opened lately, most recent first,
    /// then the latest edited to fill the list; with something typed, every
    /// project whose name holds it.
    private var projects: [Library.Item] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard wanted.isEmpty else {
            return library.items.filter { $0.name.localizedCaseInsensitiveContains(wanted) }
        }
        let opened = NSDocumentController.shared.recentDocumentURLs.map(\.standardizedFileURL)
        var seen = Set<URL>()
        var list: [Library.Item] = []
        for url in opened {
            if let item = library.items.first(where: { $0.url.standardizedFileURL == url }), seen.insert(item.url).inserted {
                list.append(item)
            }
        }
        for item in library.items.sorted(by: { $0.modified > $1.modified }) where seen.insert(item.url).inserted {
            list.append(item)
        }
        return Array(list.prefix(recentCount))
    }

    private var searchField: some View {
        HStack(spacing: Theme.space10) {
            IconView(.search, size: Theme.searchIcon)
                .foregroundStyle(Theme.inkTertiary)
            TextField("Search projects", text: $query)
                .textFieldStyle(.plain)
                .font(ThemeFont.search)
                .foregroundStyle(Theme.inkPrimary)
                .autocorrectionDisabled()
                // Return opens the first project found.
                .onSubmit { if searching, let first = projects.first { library.open(first) } }
                .onExitCommand {
                    query = ""
                    MainWindow.window.makeFirstResponder(nil)
                }
        }
        .padding(.horizontal, Theme.panelPad + 2)
        .frame(height: Theme.searchField)
        .fieldGround(corner: Theme.radiusPanel)
    }

    private func row(_ item: Library.Item) -> some View {
        Button { library.open(item) } label: {
            HStack(spacing: Theme.space12) {
                ProjectThumbnail(item: item, side: Theme.newTabThumb, radius: Theme.radiusRow, tallest: Theme.newTabThumb * 9 / 16)
                    .frame(width: Theme.newTabThumb, height: Theme.newTabThumb * 9 / 16)
                Text(item.name)
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkPrimary)
                    .lineLimit(1)
                if library.isLatest(item) { LatestTag() }
                Spacer(minLength: Theme.space12)
                Text([item.folder?.lastPathComponent,
                      item.modified.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "))
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, Theme.space8)
            .padding(.vertical, Theme.space6)
            .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                .fill(hovered == item.url ? Theme.fillHighlight : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item.url } else if hovered == item.url { hovered = nil }
        }
        .accessibilityLabel(item.name)
    }
}

/// One of the two ways to start a project, here and on Home while a
/// folder, or All Projects, is empty: an icon over its name.
struct OptionTile: View {
    let title: String
    let icon: Icon
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.space10) {
                IconView(icon, size: Theme.icon)
                Text(title)
                    .font(ThemeFont.label)
            }
            .foregroundStyle(hovering ? Theme.inkPrimary : Theme.inkSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.newTabTile)
            .background(RoundedRectangle(cornerRadius: Theme.radiusPanel)
                .fill(Theme.surfaceElevated)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusPanel).fill(hovering ? Theme.fillHighlight : .clear)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusPanel).strokeBorder(Theme.borderHairline, lineWidth: Theme.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}
