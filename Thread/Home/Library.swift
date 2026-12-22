import AppKit
import Observation
import ThreadModel

/// Everything in the projects folder, for the home screen: the projects and
/// the Home folders that group them. Twine's library, reading Thread's
/// layout: a project is its own folder (`Trip/Trip.thread`), and a Home
/// folder is any other folder one level down. Anything the Finder does shows
/// up here.
@MainActor
@Observable
final class Library {
    struct Item: Identifiable, Equatable {
        /// The project file.
        let url: URL
        /// What moves with it: its own folder, or the file when it has none.
        let container: URL
        let modified: Date
        let thumbnail: NSImage?
        /// The Home folder it is in, nil when at the top. For a project in
        /// the Trash, the folder it came from, which may be gone.
        let folder: URL?
        /// When it went to Thread's Trash, for a project there.
        var trashedOn: Date? = nil

        var id: URL { url }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    struct Folder: Identifiable, Equatable {
        let url: URL
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }

    private(set) var items: [Item] = []
    private(set) var folders: [Folder] = []
    /// The projects in Thread's Trash, newest first.
    private(set) var trashed: [Item] = []
    /// The folder the shelf shows, nil for All Projects.
    var selectedFolder: URL? {
        didSet { showsTrash = false }
    }
    /// The shelf shows the Trash. Set through `showTrash()`.
    private(set) var showsTrash = false

    func showTrash() {
        selectedFolder = nil
        showsTrash = true
    }

    var showsAll: Bool { selectedFolder == nil && !showsTrash }

    /// A note for the home screen, shown for a few seconds.
    private(set) var notice: String?
    @ObservationIgnored private var noticeTimer: Timer?

    func say(_ text: String?) {
        notice = text
        noticeTimer?.invalidate()
        guard text != nil else { return }
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.notice = nil }
        }
    }

    /// What the shelf shows: everything, or one folder's projects.
    var shownItems: [Item] {
        var shown = showsTrash ? trashed : selectedFolder.map { folder in items.filter { $0.folder == folder } } ?? items
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty { shown = shown.filter { $0.name.localizedCaseInsensitiveContains(wanted) } }
        switch order {
        case .edited:
            break
        case .opened:
            let opened = opened
            shown.sort { a, b in
                let (x, y) = (opened[a.url.path], opened[b.url.path])
                if x != y { return (x ?? -.infinity) > (y ?? -.infinity) }
                return a.modified > b.modified
            }
        case .name:
            shown.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return shown
    }

    var filter = ""

    enum Order: String, CaseIterable {
        case edited, opened, name

        var title: String {
            switch self {
            case .edited: "Last edited"
            case .opened: "Last opened"
            case .name: "Name"
            }
        }
    }

    var showsList = UserDefaults.standard.bool(forKey: "homeShowsList") {
        didSet { UserDefaults.standard.set(showsList, forKey: "homeShowsList") }
    }

    var order: Order = UserDefaults.standard.string(forKey: "homeOrder").flatMap(Order.init(rawValue:)) ?? .edited {
        didSet { UserDefaults.standard.set(order.rawValue, forKey: "homeOrder") }
    }

    /// When each project was last opened, by its path.
    private(set) var opened: [String: Double] = UserDefaults.standard.dictionary(forKey: "homeLastOpened") as? [String: Double] ?? [:]

    func noteOpened(_ url: URL) {
        opened[url.standardizedFileURL.path] = Date().timeIntervalSince1970
        UserDefaults.standard.set(opened, forKey: "homeLastOpened")
    }

    /// Projects tagged as the one in production, by path.
    private(set) var latest: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "homeLatest") ?? [])

    func isLatest(_ item: Item) -> Bool { latest.contains(item.url.path) }

    func isLatest(_ url: URL?) -> Bool { url.map { latest.contains($0.standardizedFileURL.path) } ?? false }

    func setLatest(_ item: Item, _ on: Bool) {
        if on { latest.insert(item.url.path) } else { latest.remove(item.url.path) }
        UserDefaults.standard.set(Array(latest), forKey: "homeLatest")
    }

    /// A project's tag and opening date follow it when it moves.
    private func carry(from old: URL, to new: URL) {
        let (a, b) = (old.standardizedFileURL.path, new.standardizedFileURL.path)
        if latest.remove(a) != nil {
            latest.insert(b)
            UserDefaults.standard.set(Array(latest), forKey: "homeLatest")
        }
        if let when = opened.removeValue(forKey: a) {
            opened[b] = when
            UserDefaults.standard.set(opened, forKey: "homeLastOpened")
        }
    }

    func count(in folder: Folder) -> Int { items.filter { $0.folder == folder.url }.count }

    /// Each project's picture as last read, by when it was saved.
    @ObservationIgnored private var read: [URL: (modified: Date, thumbnail: NSImage?)] = [:]

    func refresh() {
        let fm = FileManager.default
        try? Creations.ensureFolder()
        purgeTrash()
        func contents(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                          options: [.skipsHiddenFiles])) ?? []).map(\.standardizedFileURL)
        }
        func isDirectory(_ url: URL) -> Bool {
            !Creations.isProjectFile(url) && (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        /// The projects directly in `directory`: loose files, and folders
        /// that are projects. Hands back the other folders too.
        func projects(in directory: URL) -> (projects: [URL], others: [URL]) {
            var projects: [URL] = []
            var others: [URL] = []
            for url in contents(directory) {
                if Creations.isProjectFile(url) {
                    projects.append(url)
                } else if isDirectory(url) {
                    if let file = Creations.projectFile(inFolder: url) { projects.append(file) } else { others.append(url) }
                }
            }
            return (projects, others)
        }
        let top = projects(in: Creations.folder)
        folders = top.others.map(Folder.init(url:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let found = top.projects.map { ($0, nil as URL?) }
            + folders.flatMap { folder in projects(in: folder.url).projects.map { ($0, folder.url as URL?) } }

        func item(_ url: URL, in folder: URL?, trashedOn: Date? = nil) -> Item {
            func modification(_ name: String) -> Date {
                (try? url.appendingPathComponent(name).resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
            }
            let modified = max(modification(ProjectFormat.projectFileName), modification(ProjectFormat.thumbnailFileName))
            let thumbnail: NSImage?
            if let known = read[url], known.modified == modified {
                thumbnail = known.thumbnail
            } else {
                thumbnail = NSImage(contentsOf: url.appendingPathComponent(ProjectFormat.thumbnailFileName))
                read[url] = (modified, thumbnail)
            }
            return Item(url: url, container: Creations.container(of: url), modified: modified, thumbnail: thumbnail,
                        folder: folder, trashedOn: trashedOn)
        }
        let made = found.map { item($0.0, in: $0.1) }

        let log = readTrashLog()
        let inTrash = projects(in: Creations.trashFolder).projects
        trashed = inTrash.map { url in
            let key = Creations.container(of: url).lastPathComponent
            let entry = log[key]
            return item(url, in: entry?.folder.map { Creations.folder.appendingPathComponent($0, isDirectory: true).standardizedFileURL },
                        trashedOn: Self.trashDate(of: Creations.container(of: url), in: log))
        }
        .sorted { ($0.trashedOn ?? .distantPast) > ($1.trashedOn ?? .distantPast) }
        read = read.filter { url, _ in found.contains { $0.0 == url } || inTrash.contains(url) }
        items = made.sorted { $0.modified > $1.modified }
        if let selectedFolder, !folders.contains(where: { $0.url == selectedFolder }) { self.selectedFolder = nil }
    }

    // MARK: Trash

    /// Thread's own Trash, as Twine's: a hidden folder in the projects
    /// folder, never the Mac's. A project stays there `trashDays` days,
    /// then is deleted for good as the home screen next looks. What went in
    /// when, and from which folder, is kept in `Trashed.json` there.
    struct TrashEntry: Codable {
        var trashed: Date
        var folder: String?
        var name: String?
    }

    static let trashDays = 30

    private static var trashLogURL: URL { Creations.trashFolder.appendingPathComponent("Trashed.json") }

    private func readTrashLog() -> [String: TrashEntry] {
        guard let data = try? Data(contentsOf: Self.trashLogURL) else { return [:] }
        return (try? JSONDecoder().decode([String: TrashEntry].self, from: data)) ?? [:]
    }

    private func writeTrashLog(_ log: [String: TrashEntry]) {
        guard let data = try? JSONEncoder().encode(log) else { return }
        try? data.write(to: Self.trashLogURL, options: .atomic)
    }

    private static func trashDate(of url: URL, in log: [String: TrashEntry]) -> Date {
        log[url.lastPathComponent]?.trashed
            ?? (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
            ?? Date()
    }

    func isTrashed(_ item: Item) -> Bool { item.trashedOn != nil }

    /// Whole days before a project in the Trash is deleted for good.
    func daysLeft(_ item: Item) -> Int? {
        guard let on = item.trashedOn else { return nil }
        let left = Double(Self.trashDays) - Date().timeIntervalSince(on) / 86_400
        return max(Int(left.rounded(.up)), 1)
    }

    private func purgeTrash() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Creations.trashFolder.path) else { return }
        let found = ((try? fm.contentsOfDirectory(at: Creations.trashFolder, includingPropertiesForKeys: [.addedToDirectoryDateKey],
                                                   options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.lastPathComponent != "Trashed.json" }
        var log = readTrashLog()
        let before = log.count
        var kept = Set<String>()
        for url in found {
            if Date().timeIntervalSince(Self.trashDate(of: url, in: log)) > Double(Self.trashDays) * 86_400,
               (try? fm.removeItem(at: url)) != nil {
                continue
            }
            kept.insert(url.lastPathComponent)
        }
        log = log.filter { kept.contains($0.key) }
        if log.count != before { writeTrashLog(log) }
    }

    /// Moves a project's container into the Trash, noting when and from
    /// which folder. The caller refreshes.
    private func trash(_ item: Item) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: Creations.trashFolder, withIntermediateDirectories: true)
            let target = Self.freeURL(for: item.container.lastPathComponent, in: Creations.trashFolder)
            try fm.moveItem(at: item.container, to: target)
            var log = readTrashLog()
            log[target.lastPathComponent] = TrashEntry(trashed: Date(), folder: item.folder?.lastPathComponent,
                                                       name: item.container.lastPathComponent)
            writeTrashLog(log)
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Back where it came from: its folder, made again if it has gone, or
    /// the top. A name taken there gets a number.
    func putBack(_ item: Item) {
        let fm = FileManager.default
        let entry = readTrashLog()[item.container.lastPathComponent]
        var destination = Creations.folder
        if let folder = item.folder {
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                destination = folder
            } catch {
                NSApp.presentError(error)
                return
            }
        }
        let target = Self.freeURL(for: entry?.name ?? item.container.lastPathComponent, in: destination)
        do {
            try fm.moveItem(at: item.container, to: target)
            forgetTrashed(item.container)
        } catch {
            NSApp.presentError(error)
        }
        refresh()
    }

    private func forgetTrashed(_ url: URL) {
        var log = readTrashLog()
        guard log.removeValue(forKey: url.lastPathComponent) != nil else { return }
        writeTrashLog(log)
    }

    func deleteForever(_ item: Item) {
        confirmDeleting("Delete \u{201C}\(item.name)\u{201D} for good?", button: "Delete") { [weak self] in
            guard let self else { return }
            do {
                try FileManager.default.removeItem(at: item.container)
                self.forgetTrashed(item.container)
            } catch {
                NSApp.presentError(error)
            }
            self.refresh()
        }
    }

    func emptyTrash() {
        let all = trashed
        guard !all.isEmpty else { return }
        let n = all.count
        confirmDeleting("Delete the \(n == 1 ? "project" : "\(n) projects") in the Trash for good?", button: "Empty Trash") { [weak self] in
            guard let self else { return }
            for item in all { try? FileManager.default.removeItem(at: item.container) }
            self.writeTrashLog(self.readTrashLog().filter { name, _ in !all.contains { $0.container.lastPathComponent == name } })
            self.refresh()
        }
    }

    private func confirmDeleting(_ message: String, button: String, then: @escaping () -> Void) {
        Dialog.ask(message, "This cannot be undone. Copied media in the project's folder go with it; linked files stay where they are.", [
            .init(title: "Cancel", isCancel: true) {},
            .init(title: button, kind: .danger, isDefault: true, action: then),
        ])
    }

    /// The first of `name`, `name 2`, `name 3` free in `directory`.
    private static func freeURL(for name: String, in directory: URL) -> URL {
        let file = name as NSString
        var target = directory.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            let base = "\(file.deletingPathExtension) \(n)"
            target = directory.appendingPathComponent(file.pathExtension.isEmpty ? base : "\(base).\(file.pathExtension)")
            n += 1
        }
        return target
    }

    /// Closes the open projects among `items` once each has saved, then goes on.
    private func closing(_ items: [Item], then: @escaping () -> Void) {
        let open = items.compactMap { openDocument(at: $0.url) }
        guard !open.isEmpty else { return then() }
        var left = open.count
        for document in open {
            OpenProjects.shared.close(document) {
                left -= 1
                if left == 0 { then() }
            }
        }
    }

    // MARK: Folders

    @discardableResult
    func newFolder(named name: String) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.hasPrefix("."),
              (trimmed as NSString).pathExtension != ProjectFormat.fileExtension else { NSSound.beep(); return nil }
        let url = Creations.folder.appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            say("There is already a folder called \u{201C}\(trimmed)\u{201D}.")
            return nil
        }
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) } catch {
            NSApp.presentError(error)
            return nil
        }
        refresh()
        return url.standardizedFileURL
    }

    func rename(_ folder: Folder, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != folder.name, !trimmed.contains("/"), !trimmed.hasPrefix(".") else { return }
        let target = folder.url.deletingLastPathComponent().appendingPathComponent(trimmed, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            return say("There is already a folder called \u{201C}\(trimmed)\u{201D}.")
        }
        do {
            try Creations.coordinatedMove(folder.url, to: target)
        } catch {
            NSApp.presentError(error)
            return
        }
        if selectedFolder == folder.url { selectedFolder = target.standardizedFileURL }
        refresh()
    }

    func reveal(_ folder: Folder) {
        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
    }

    /// The projects in the folder go to Thread's Trash, each to be put back
    /// into a folder of the same name, and the folder goes.
    func moveToTrash(_ folder: Folder) {
        let projects = items.filter { $0.folder == folder.url }
        closing(projects) { [weak self] in
            guard let self else { return }
            for item in projects { self.trash(item) }
            let fm = FileManager.default
            let left = (try? fm.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            do {
                if left.isEmpty { try fm.removeItem(at: folder.url) } else { try fm.trashItem(at: folder.url, resultingItemURL: nil) }
            } catch {
                NSApp.presentError(error)
            }
            self.refresh()
        }
    }

    /// Moves a project into `folder`, or out to the top when nil.
    func move(_ url: URL, to folder: URL?) {
        guard let item = (items + trashed).first(where: { $0.url == url.standardizedFileURL }) else { return }
        let destination = folder ?? Creations.folder
        guard item.container.deletingLastPathComponent().standardizedFileURL != destination.standardizedFileURL else { return }
        let fromTrash = isTrashed(item)
        let name = fromTrash ? readTrashLog()[item.container.lastPathComponent]?.name ?? item.container.lastPathComponent
            : item.container.lastPathComponent
        let target = Self.freeURL(for: name, in: destination)
        do {
            try Creations.coordinatedMove(item.container, to: target)
            if fromTrash { forgetTrashed(item.container) }
            carry(from: item.url, to: item.url.path.replacingOccurrences(of: item.container.path, with: target.path).asFileURL)
        } catch {
            NSApp.presentError(error)
        }
        refresh()
    }

    func isProject(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        return items.contains { $0.url == url } || trashed.contains { $0.url == url }
    }

    // MARK: Projects

    func open(_ item: Item) {
        NSDocumentController.shared.openDocument(withContentsOf: item.url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }

    /// Into the folder showing, if one is. From footage, the import panel
    /// opens over the new project.
    func newProject(importing: Bool = false) {
        (NSDocumentController.shared as? DocumentController)?.createAndOpenProject(in: selectedFolder, importing: importing)
    }

    /// A project's folder and file are renamed together. An open project
    /// follows, as the moves are coordinated. They are made in the
    /// background: the second waits until the open project has heard of the
    /// first, on the main thread, so made there they froze the app with the
    /// folder renamed and the file not (22 December 2026). `failed` is given
    /// what stopped it; without it, Home says so.
    func rename(_ item: Item, to newName: String, failed: ((String) -> Void)? = nil) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name, !trimmed.contains("/"), !trimmed.hasPrefix(".") else { return }
        let ownFolder = item.container != item.url
        let parent = item.container.deletingLastPathComponent()
        let target = ownFolder ? parent.appendingPathComponent(trimmed, isDirectory: true)
            : parent.appendingPathComponent(trimmed).appendingPathExtension(ProjectFormat.fileExtension)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            let problem = "There is already a project called \u{201C}\(trimmed)\u{201D} here."
            if let failed { failed(problem) } else { say(problem) }
            return
        }
        let (old, container) = (item.url, item.container)
        let inside = target.appendingPathComponent(old.lastPathComponent)
        let new = ownFolder ? target.appendingPathComponent(trimmed).appendingPathExtension(ProjectFormat.fileExtension) : target
        Task {
            do {
                try await Task.detached {
                    try Creations.coordinatedMove(container, to: target)
                    if ownFolder { try Creations.coordinatedMove(inside, to: new) }
                }.value
                carry(from: old, to: new)
            } catch {
                NSApp.presentError(error)
            }
            OpenProjects.shared.noteRenamed()
            refresh()
        }
    }

    /// Renames an open project from its own tab.
    func rename(_ document: ProjectDocument, to newName: String, failed: @escaping (String) -> Void) {
        guard let url = document.fileURL else { return }
        rename(Item(url: url, container: Creations.container(of: url), modified: Date(), thumbnail: nil, folder: nil),
               to: newName, failed: failed)
    }

    /// Beside the original, with its folder and copied media.
    func duplicate(_ item: Item) {
        let parent = item.container.deletingLastPathComponent()
        let name = Creations.freeName("\(item.name) copy", in: parent)
        do {
            if item.container != item.url {
                let target = parent.appendingPathComponent(name, isDirectory: true)
                try FileManager.default.copyItem(at: item.container, to: target)
                try FileManager.default.moveItem(at: target.appendingPathComponent(item.url.lastPathComponent),
                                                 to: target.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension))
            } else {
                try FileManager.default.copyItem(at: item.url, to: parent.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension))
            }
        } catch {
            NSApp.presentError(error)
        }
        refresh()
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// To Thread's Trash, where it can be put back. An open project saves
    /// and closes first.
    func moveToTrash(_ item: Item) {
        guard !isTrashed(item) else { return }
        closing([item]) { [weak self] in
            self?.trash(item)
            self?.refresh()
        }
    }

    private func openDocument(at url: URL) -> ProjectDocument? {
        NSDocumentController.shared.documents
            .first { $0.fileURL?.standardizedFileURL == url.standardizedFileURL } as? ProjectDocument
    }
}

private extension String {
    var asFileURL: URL { URL(fileURLWithPath: self) }
}
