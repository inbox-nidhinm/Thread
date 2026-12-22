import AppKit
import ThreadEditing
import ThreadModel

/// One `.thread` project. It saves itself a moment after every change
/// (`autosavesInPlace`), so nothing is ever unsaved. Named plainly for the
/// Objective-C runtime, as Info.plist names it.
@objc(ProjectDocument)
final class ProjectDocument: NSDocument {
    let store = ProjectStore(project: Project())

    override init() {
        super.init()
        // The document counts changes from the store's undo steps, which is
        // what makes it save.
        undoManager = store.undoManager
        hasUndoManager = true
    }

    nonisolated override class var autosavesInPlace: Bool { true }

    // MARK: When it saves

    /// How long after the last change it saves.
    private static let saveDelay: TimeInterval = 1
    private var saveTimer: Timer?

    /// AppKit asks for this after every change. Its own timing is about 15
    /// seconds; this saves one second after the last of a run of changes.
    /// Closing, quitting and leaving the app save at once, as ever.
    override func scheduleAutosaving() { save(after: Self.saveDelay) }

    private func save(after delay: TimeInterval) {
        saveTimer?.invalidate()
        saveTimer = nil
        guard hasUnautosavedChanges else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveWhenIdle() }
        }
        RunLoop.main.add(timer, forMode: .common)
        saveTimer = timer
    }

    /// A save holds the main thread for a few frames, so it waits for a drag
    /// or playback to end.
    private func saveWhenIdle() {
        saveTimer = nil
        guard hasUnautosavedChanges else { return }
        guard !isChangingPlace, !editor.isPlaying, NSEvent.pressedMouseButtons == 0 else { return save(after: Self.saveDelay) }
        autosave(withImplicitCancellability: true) { [weak self] error in
            // Tried again in a while; closing says why it cannot be saved.
            if error != nil { self?.save(after: 15) }
        }
    }

    /// Its file is being put in another place: saves wait until it is there.
    var isChangingPlace = false

    /// Its file is at `url` now. The document is registered again as the
    /// one using that file, or a later rename or move would pass it by.
    func follow(to url: URL) {
        NSFileCoordinator.removeFilePresenter(self)
        fileURL = url
        fileModificationDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        NSFileCoordinator.addFilePresenter(self)
    }

    /// Saves what is not saved yet, and waits for it.
    func saveNow() async throws {
        guard hasUnautosavedChanges else { return }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            autosave(withImplicitCancellability: false) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    /// Reads and saves stay on the main thread, where the store lives. A
    /// project file is small (the media are beside it, not in it), so this
    /// costs little; Twine's background saving can come over when a project
    /// grows large enough to need it.
    nonisolated override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { false }

    /// The editor's state beyond the project: panels, selection, playhead.
    private(set) lazy var editor: EditorModel = {
        let model = EditorModel(store: store)
        model.document = self
        return model
    }()

    override func makeWindowControllers() {
        addWindowController(EditorWindowController(document: self))
        editor.followMissing()
        editor.followProxies()
    }

    /// The file was renamed or moved, from Home, the title or the Finder:
    /// the tab and the title read the name again.
    nonisolated override var fileURL: URL? {
        didSet {
            guard fileURL != oldValue else { return }
            Task { @MainActor in
                OpenProjects.shared.noteRenamed()
                // Proxies and the cache may be in its folder.
                if !windowControllers.isEmpty { editor.placesChanged() }
            }
        }
    }

    /// The project's name, as the home screen and the tab show it.
    var name: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? displayName
    }

    /// The Home folder it is in, or All Projects at the top, as Home names
    /// them.
    var folderName: String {
        guard let fileURL else { return "" }
        let parent = Creations.container(of: fileURL).deletingLastPathComponent().standardizedFileURL
        return parent.path == Creations.folder.path ? "All Projects" : parent.lastPathComponent
    }

    /// Saves whatever is not saved yet, then closes and runs `then`. If the
    /// save fails, asks whether to close anyway.
    func closeAfterSaving(then: @escaping () -> Void) {
        guard hasUnautosavedChanges || isDocumentEdited else {
            close()
            return then()
        }
        autosave(withImplicitCancellability: false) { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return then() }
                guard let error else {
                    self.close()
                    return then()
                }
                let nsError = error as NSError
                let reason = [nsError.localizedDescription, nsError.localizedFailureReason].compactMap { $0 }.joined(separator: " ")
                Dialog.ask("\u{201C}\(self.name)\u{201D} couldn't be saved.", reason, [
                    .init(title: "Close Without Saving", kind: .danger) { [weak self] in
                        self?.close()
                        then()
                    },
                    .init(title: "Try Again", kind: .primary, isDefault: true) { [weak self] in
                        guard let self else { return then() }
                        self.closeAfterSaving(then: then)
                    },
                ])
            }
        }
    }

    nonisolated override func read(from fileWrapper: FileWrapper, ofType typeName: String) throws {
        guard fileWrapper.isDirectory,
              let file = fileWrapper.fileWrappers?[ProjectFormat.projectFileName],
              file.isRegularFile,
              let data = file.regularFileContents else {
            throw ProjectFileError.unreadable
        }
        let project = try ProjectFormat.decode(data)
        MainActor.assumeIsolated { store.reset(to: project) }
    }

    nonisolated override func fileWrapper(ofType typeName: String) throws -> FileWrapper {
        let (project, url) = MainActor.assumeIsolated { (store.project, fileURL) }
        let data = try ProjectFormat.encode(project)
        // Keep whatever else is in the package as it is, replacing only the
        // project file and the versions.
        let package = FileWrapper(directoryWithFileWrappers: [:])
        var versions: [ProjectVersion: FileWrapper] = [:]
        var before: FileWrapper?
        if let url, let existing = try? FileWrapper(url: url, options: .immediate), let children = existing.fileWrappers {
            before = children[ProjectFormat.projectFileName]
            for (name, child) in children[ProjectVersion.folderName]?.fileWrappers ?? [:] {
                if let version = ProjectVersion(fileName: name) { versions[version] = child }
            }
            // Read from disk they have their names; naming one again, while it
            // is still in the package it was read from, throws.
            for (name, child) in children where name != ProjectFormat.projectFileName && name != ProjectVersion.folderName {
                package.addFileWrapper(child)
            }
        }
        let file = FileWrapper(regularFileWithContents: data)
        file.preferredFilename = ProjectFormat.projectFileName
        package.addFileWrapper(file)
        let had = Set(versions.keys), newest = versions.max { $0.key.date < $1.key.date }?.value.regularFileContents
        let old = before?.regularFileContents
        let oldDate = before?.fileAttributes[FileAttributeKey.modificationDate.rawValue] as? Date
        let (added, gone) = MainActor.assumeIsolated { versionChanges(had: had, newest: newest, before: old, on: oldDate, saving: data) }
        for (version, packed) in added {
            let file = FileWrapper(regularFileWithContents: packed)
            file.preferredFilename = version.fileName
            versions[version] = file
        }
        for version in gone { versions[version] = nil }
        if !versions.isEmpty {
            let folder = FileWrapper(directoryWithFileWrappers: [:])
            folder.preferredFilename = ProjectVersion.folderName
            for child in versions.values { folder.addFileWrapper(child) }
            package.addFileWrapper(folder)
        }
        return package
    }

    // MARK: Versions

    /// Versions to go into the package with the next save. Each stays here
    /// until a save finds it there, so a failed save loses none.
    private var toKeep: [ProjectVersion: Data] = [:]
    /// When one was last kept without being asked for.
    private var lastKept: Date?

    /// What a save adds to the package's versions, and the old ones it lets
    /// go. Every ten minutes at most, the project as it was before this save
    /// is kept: the first save after opening keeps it as it was left.
    private func versionChanges(had: Set<ProjectVersion>, newest: Data?, before: Data?, on date: Date?,
                                saving data: Data) -> (added: [ProjectVersion: Data], gone: Set<ProjectVersion>) {
        let now = Date()
        toKeep = toKeep.filter { !had.contains($0.key) }
        if lastKept.map({ now.timeIntervalSince($0) >= ProjectVersion.interval }) ?? true,
           let before, before != data, (try? ProjectFormat.decode(before))?.isBlank == false,
           let packed = try? ProjectVersion.pack(before) {
            if newest != packed { toKeep[ProjectVersion(date: date ?? now, isKept: false)] = packed }
            lastKept = now
        }
        return (toKeep, ProjectVersion.thinned(Array(had.union(toKeep.keys)), now: now))
    }

    /// Keeps the project as it is now, and saves.
    func keepVersion(asked: Bool) {
        guard let packed = try? ProjectVersion.pack(ProjectFormat.encode(store.project)) else { return }
        toKeep[ProjectVersion(date: Date(), isKept: asked)] = packed
        updateChangeCount(.changeDone)
        autosave(withImplicitCancellability: false) { [weak self] error in
            guard let self else { return }
            if let error { _ = self.presentError(error) } else { self.editor.versionsChanged() }
        }
    }

    private var versionsFolder: URL? { fileURL?.appending(path: ProjectVersion.folderName, directoryHint: .isDirectory) }

    /// The versions kept, newest first.
    func versions() -> [ProjectVersion] {
        guard let versionsFolder else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: versionsFolder.path)) ?? []
        return names.compactMap(ProjectVersion.init(fileName:)).sorted { $0.date > $1.date }
    }

    func read(_ version: ProjectVersion) throws -> Project {
        guard let versionsFolder else { throw ProjectFileError.unreadable }
        return try ProjectFormat.decode(ProjectVersion.unpack(Data(contentsOf: versionsFolder.appending(path: version.fileName))))
    }

    /// Errors show as sheets on the one window, where captures see them.
    override func presentError(_ error: Error) -> Bool {
        presentError(error, modalFor: MainWindow.window, delegate: nil, didPresent: nil, contextInfo: nil)
        return false
    }
}
