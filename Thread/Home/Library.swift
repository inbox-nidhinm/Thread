import AppKit
import Observation
import ThreadEditing
import ThreadMedia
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
        didSet {
            showsTrash = false
            showsSettings = false
        }
    }
    /// Settings takes the shelf's place.
    var showsSettings = false {
        didSet { if showsSettings { showsTrash = false } }
    }
    /// What Thread has been, on a card over Home.
    var showsVersionHistory = false
    /// What the ⌘K card offers while it is up, over Home or the New project
    /// tab.
    var search: SearchSource?
    /// The shelf shows the Trash. Set through `showTrash()`.
    private(set) var showsTrash = false

    func showTrash() {
        selectedFolder = nil
        showsTrash = true
    }

    var showsAll: Bool { selectedFolder == nil && !showsTrash && !showsSettings }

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
        elsewhere[a] = nil
        if !Creations.holds(Creations.container(of: new).deletingLastPathComponent()) { noteElsewhere(new) }
    }

    /// Projects moved out of the projects folder, which Home still lists
    /// (22 December 2026): each file's path, and a bookmark for one the
    /// Finder has moved since. One on a disk that is not there now is kept
    /// here and not shown.
    private var elsewhere = UserDefaults.standard.dictionary(forKey: "homeElsewhere") as? [String: Data] ?? [:] {
        didSet { if elsewhere != oldValue { UserDefaults.standard.set(elsewhere, forKey: "homeElsewhere") } }
    }

    private func noteElsewhere(_ file: URL) {
        elsewhere[file.standardizedFileURL.path] = (try? file.bookmarkData()) ?? Data()
    }

    /// Makes `folder` the projects folder. The projects made so far stay
    /// where they are, and Home still lists them.
    func keepProjects(in folder: URL) {
        guard folder.standardizedFileURL != Creations.folder.standardizedFileURL else { return }
        for item in items { noteElsewhere(item.url) }
        selectedFolder = nil
        Creations.setFolder(folder)
        showsSettings = true
        refresh()
    }

    func isElsewhere(_ item: Item) -> Bool { elsewhere[item.url.path] != nil }

    /// Where those projects are now.
    private func findElsewhere() -> [URL] {
        var found: [URL] = []
        for (path, bookmark) in elsewhere {
            if FileManager.default.fileExists(atPath: path) {
                // Back in the projects folder, which lists it by itself.
                if Creations.holds(Creations.container(of: path.asFileURL).deletingLastPathComponent()) {
                    elsewhere[path] = nil
                    continue
                }
                found.append(path.asFileURL.standardizedFileURL)
                continue
            }
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: url.path), !url.pathComponents.contains(".Trash"),
                  !url.pathComponents.contains(".Trashes") else { continue }
            elsewhere[path] = nil
            if !Creations.holds(Creations.container(of: url).deletingLastPathComponent()) {
                noteElsewhere(url)
                found.append(url.standardizedFileURL)
            }
        }
        return found
    }

    func count(in folder: Folder) -> Int { items.filter { $0.folder == folder.url }.count }

    /// Each project's picture as last read, by when it was saved.
    @ObservationIgnored private var read: [URL: (modified: Date, thumbnail: NSImage?)] = [:]
    /// The projects a picture has been drawn for, or could not be.
    @ObservationIgnored var triedThumbnails = Set<String>()

    /// Its picture is read again at the next refresh.
    func forget(_ url: URL) { read[url] = nil }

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
            + findElsewhere().map { ($0, nil) }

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
        drawMissingThumbnails()
    }

    // MARK: Trash

    /// Thread's own Trash, as Twine's: a hidden folder in the projects
    /// folder, never the Mac's. A project stays there `AppSettings.trashDays`
    /// days, then is deleted for good as the home screen next looks. What went in
    /// when, and from which folder, is kept in `Trashed.json` there.
    struct TrashEntry: Codable {
        var trashed: Date
        var folder: String?
        var name: String?
    }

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

    /// Whole days before a project in the Trash is deleted for good; nil when
    /// Settings keeps them until it is emptied.
    func daysLeft(_ item: Item) -> Int? {
        let days = AppSettings.shared.trashDays
        guard days > 0, let on = item.trashedOn else { return nil }
        let left = Double(days) - Date().timeIntervalSince(on) / 86_400
        return max(Int(left.rounded(.up)), 1)
    }

    private func purgeTrash() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Creations.trashFolder.path) else { return }
        let found = ((try? fm.contentsOfDirectory(at: Creations.trashFolder, includingPropertiesForKeys: [.addedToDirectoryDateKey],
                                                   options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.lastPathComponent != "Trashed.json" }
        let days = AppSettings.shared.trashDays
        var log = readTrashLog()
        let before = log.count
        var kept = Set<String>()
        for url in found {
            if days > 0, Date().timeIntervalSince(Self.trashDate(of: url, in: log)) > Double(days) * 86_400,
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
        settling(folder.url) { [weak self] in
            do {
                try Creations.coordinatedMove(folder.url, to: target)
            } catch {
                NSApp.presentError(error)
                return
            }
            guard let self else { return }
            if selectedFolder == folder.url { selectedFolder = target.standardizedFileURL }
            refresh()
        }
    }

    /// Runs `then` once every open project in `folder` is saved: a save is
    /// written in the background, and its files must not move meanwhile.
    private func settling(_ folder: URL, then: @escaping () -> Void) {
        let inside = folder.standardizedFileURL.path + "/"
        let open = NSDocumentController.shared.documents.compactMap { $0 as? ProjectDocument }
            .filter { $0.fileURL?.standardizedFileURL.path.hasPrefix(inside) == true }
        var left = open.count + 1
        func oneDone() {
            left -= 1
            if left == 0 { then() }
        }
        for document in open { document.whenSaved { oneDone() } }
        oneDone()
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
        guard isTrashed(item) else {
            // Its own tab says how it goes, when it has one.
            if let document = openDocument(at: item.url) { return document.editor.move(to: destination) }
            Task {
                do { try await relocate(item.url, to: destination) } catch { say(error.localizedDescription) }
            }
            return
        }
        let name = readTrashLog()[item.container.lastPathComponent]?.name ?? item.container.lastPathComponent
        let target = Self.freeURL(for: name, in: destination)
        do {
            try Creations.coordinatedMove(item.container, to: target)
            forgetTrashed(item.container)
            carry(from: item.url, to: item.url.path.replacingOccurrences(of: item.container.path, with: target.path).asFileURL)
        } catch {
            NSApp.presentError(error)
        }
        refresh()
    }

    struct MoveProblem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Moves a project into `directory`, anywhere on the Mac: its own folder
    /// with its copied media, an open project following. On the same disk
    /// that is instant. To another disk the folder is copied first, the
    /// project still open and in use, then its file once more with the last
    /// edits in it, and only then is the old folder deleted; `progress`
    /// hears how far the copy is.
    func relocate(_ file: URL, to directory: URL, progress: @escaping (Double) -> Void = { _ in }) async throws {
        let file = file.standardizedFileURL, directory = directory.standardizedFileURL
        let container = Creations.container(of: file), fm = FileManager.default
        let name = file.deletingPathExtension().lastPathComponent
        guard container.deletingLastPathComponent().standardizedFileURL.path != directory.path else { return }
        guard directory.path != container.path, !directory.path.hasPrefix(container.path + "/") else {
            throw MoveProblem("A project cannot go inside its own folder.")
        }
        let ownFolder = container != file
        let beside = file.deletingLastPathComponent()
        if !ownFolder, fm.fileExists(atPath: beside.appendingPathComponent(MediaPlacement.mediaFolderName).path) {
            // Moved alone, it would lose the media beside it.
            throw MoveProblem("The project's folder is called \u{201C}\(beside.lastPathComponent)\u{201D}. Give the project the same name, then move it.")
        }
        let target = directory.appendingPathComponent(container.lastPathComponent, isDirectory: true).standardizedFileURL
        guard !fm.fileExists(atPath: target.path) else {
            throw MoveProblem("There is already a project called \u{201C}\(name)\u{201D} there.")
        }
        let new = ownFolder ? target.appendingPathComponent(file.lastPathComponent) : target
        defer {
            OpenProjects.shared.noteRenamed()
            refresh()
        }
        guard !ProjectMove.onSameDisk(container, directory) else {
            let document = openDocument(at: file)
            document?.isChangingPlace = true
            defer { document?.isChangingPlace = false }
            await document?.settled()
            try await Task.detached { try Creations.coordinatedMove(container, to: target) }.value
            carry(from: file, to: new)
            // It hears of the move by itself, but only a moment later, and
            // its media would be looked for in the old place until then.
            document?.follow(to: new)
            return
        }

        let (heard, tell) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let listening = Task { for await done in heard { progress(done) } }
        let staging = Task.detached { try ProjectMove.stage(container, in: directory) { tell.yield($0) } }
        let copy: URL
        do {
            defer {
                tell.finish()
                listening.cancel()
            }
            copy = try await staging.value
        }
        let document = openDocument(at: file)
        document?.isChangingPlace = true
        defer { document?.isChangingPlace = false }
        do {
            guard fm.fileExists(atPath: file.path) else { throw MoveProblem("The project was renamed or moved meanwhile, so it was left where it is.") }
            try await document?.saveNow()
            document?.editor.isPlaying = false
            try await Task.detached {
                let inside = ownFolder ? copy.appending(path: file.lastPathComponent) : copy
                try FileManager.default.removeItem(at: inside)
                try FileManager.default.copyItem(at: file, to: inside)
                try FileManager.default.moveItem(at: copy, to: target)
            }.value
        } catch {
            try? fm.removeItem(at: copy)
            throw error
        }
        carry(from: file, to: new)
        if let document {
            document.follow(to: new)
            let inside = ownFolder ? ProjectMove.relinked(document.store.project.media, from: container, to: target) : []
            if !inside.isEmpty { document.store.perform(.relinkMedia(inside)) }
        } else if ownFolder {
            let data = new.appendingPathComponent(ProjectFormat.projectFileName)
            if var project = try? ProjectFormat.decode(Data(contentsOf: data)) {
                let inside = ProjectMove.relinked(project.media, from: container, to: target)
                if !inside.isEmpty {
                    EditorCommand.relinkMedia(inside).apply(to: &project)
                    try? Creations.write(project, to: new)
                }
            }
        }
        do {
            try await Task.detached { try FileManager.default.removeItem(at: container) }.value
        } catch {
            throw MoveProblem("The project moved, but its old folder could not be deleted: \(error.localizedDescription)")
        }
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

    /// Into the folder showing, if one is. From footage, the files are
    /// chosen first.
    func newProject(fromFootage: Bool = false) {
        let documents = NSDocumentController.shared as? DocumentController
        if fromFootage {
            documents?.startFromFootage(in: selectedFolder)
        } else {
            documents?.createAndOpenProject(in: selectedFolder)
        }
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
            let document = openDocument(at: old)
            document?.isChangingPlace = true
            defer { document?.isChangingPlace = false }
            await document?.settled()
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
    /// An open project is saved first, so the copy has the last edits.
    func duplicate(_ item: Item) {
        guard let document = openDocument(at: item.url) else { return copy(item) }
        document.whenSaved { [weak self] in self?.copy(item) }
    }

    private func copy(_ item: Item) {
        let parent = item.container.deletingLastPathComponent()
        let name = Creations.freeName("\(item.name) copy", in: parent)
        do {
            if item.container != item.url {
                let target = parent.appendingPathComponent(name, isDirectory: true)
                try FileManager.default.copyItem(at: item.container, to: target)
                try FileManager.default.moveItem(at: target.appendingPathComponent(item.url.lastPathComponent),
                                                 to: target.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension))
                if isElsewhere(item) { noteElsewhere(target.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension)) }
            } else {
                let target = parent.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension)
                try FileManager.default.copyItem(at: item.url, to: target)
                if isElsewhere(item) { noteElsewhere(target) }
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
    /// and closes first. One kept outside the projects folder goes to the
    /// Mac's Trash, on its own disk, as its files could be large.
    func moveToTrash(_ item: Item) {
        guard !isTrashed(item) else { return }
        closing([item]) { [weak self] in
            guard let self else { return }
            if self.isElsewhere(item) {
                do {
                    try FileManager.default.trashItem(at: item.container, resultingItemURL: nil)
                    self.elsewhere[item.url.path] = nil
                    self.say("\u{201C}\(item.name)\u{201D} is in the Mac's Trash.")
                } catch {
                    NSApp.presentError(error)
                }
            } else {
                self.trash(item)
            }
            self.refresh()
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
