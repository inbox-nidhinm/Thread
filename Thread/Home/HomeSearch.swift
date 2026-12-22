import AppKit
import Theme

/// What the ⌘K card offers on the home screen and in the New project tab, as
/// Twine's: every project by name (the latest few with nothing typed), with
/// what its right-click menu does a Tab away; the folders; New Folder and
/// Settings; and the menu commands that can run here.
extension Library {
    func searchSource() -> SearchSource {
        let latest = 6
        let projects = items.enumerated().map { i, item in projectItem(item, onlyWhenSearching: i >= latest) }
        let home = OpenProjects.shared.showsHome
        let folders = [SearchItem(id: "folder.all", title: "All Projects", icon: .dashboard,
                                  isOn: home && showsAll, run: { [weak self] in self?.onHome { $0.selectedFolder = nil } }),
                       SearchItem(id: "folder.trash", title: "Trash", icon: .trash,
                                  isOn: home && showsTrash, run: { [weak self] in self?.onHome { $0.showTrash() } })]
            + self.folders.map { folder in
                SearchItem(id: "folder.\(folder.url.path)", title: folder.name, icon: .folder,
                           isOn: home && !showsSettings && !showsTrash && selectedFolder == folder.url,
                           run: { [weak self] in self?.onHome { $0.selectedFolder = folder.url } })
            }
        let commands = [
            SearchItem(id: "home.footage", title: "New Project from Footage…", icon: .fileImport, keywords: ["import", "start"],
                       run: { [weak self] in self?.newProject(fromFootage: true) }),
            SearchItem(id: "home.newFolder", title: "New Folder", icon: .folder, keywords: ["make", "create"],
                       naming: ("New Folder", "", { [weak self] name in
                self?.onHome { if let url = $0.newFolder(named: name) { $0.selectedFolder = url } }
            })),
            SearchItem(id: "home.settings", title: "Settings", icon: .settings,
                       keywords: ["preferences", "options"], run: { [weak self] in self?.onHome { $0.showsSettings = true } }),
        ]
        return SearchSource(sections: [SearchSection(title: "Projects", items: projects),
                                       SearchSection(title: "Folders", items: folders),
                                       SearchSection(title: "Home", items: commands)].filter { !$0.items.isEmpty }
                                + MainMenu.searchSections(except: [#selector(AppDelegate.showSettings(_:))]),
                            recentsKey: "searchRecents.home")
    }

    /// Chosen in the New project tab, what Home shows is shown there (Twine
    /// changes it out of sight).
    private func onHome(_ then: (Library) -> Void) {
        OpenProjects.shared.showHome()
        then(self)
    }

    /// A project: Return opens it; Tab shows its right-click menu's items.
    private func projectItem(_ item: Item, onlyWhenSearching: Bool) -> SearchItem {
        SearchItem(id: "project.\(item.url.path)", title: item.name,
                   detail: item.folder?.lastPathComponent, thumbnail: item.thumbnail, swatch: Theme.fillHighlightStrong,
                   onlyWhenSearching: onlyWhenSearching, run: { [weak self] in self?.open(item) },
                   more: { [weak self] in self?.projectCommands(item) ?? [] })
    }

    /// The project card's right-click menu, as the card lists it.
    private func projectCommands(_ item: Item) -> [SearchItem] {
        let key = "project.\(item.url.path)"
        var commands = [
            SearchItem(id: "\(key).open", title: "Open", icon: .folderOpen, run: { [weak self] in self?.open(item) }),
            SearchItem(id: "\(key).rename", title: "Rename", icon: .edit,
                       naming: ("Rename", item.name, { [weak self] name in self?.rename(item, to: name) })),
            SearchItem(id: "\(key).duplicate", title: "Duplicate", icon: .copy, run: { [weak self] in self?.duplicate(item) }),
            SearchItem(id: "\(key).tag", title: isLatest(item) ? "Remove Production Tag" : "Tag as Production", icon: .check,
                       run: { [weak self] in if let self { setLatest(item, !isLatest(item)) } }),
            SearchItem(id: "\(key).finder", title: "Show in Finder", icon: .folderOpen, run: { [weak self] in self?.reveal(item) }),
        ]
        commands += folders.filter { $0.url != item.folder }.map { folder in
            SearchItem(id: "\(key).move.\(folder.url.path)", title: "Move to \(folder.name)", icon: .folder,
                       run: { [weak self] in self?.move(item.url, to: folder.url) })
        }
        if item.folder != nil {
            commands.append(SearchItem(id: "\(key).out", title: "Move Out of the Folder", icon: .folder,
                                       run: { [weak self] in self?.move(item.url, to: nil) }))
        }
        commands.append(SearchItem(id: "\(key).trash", title: "Move to Trash", icon: .trash,
                                   run: { [weak self] in self?.moveToTrash(item) }))
        return commands
    }
}
