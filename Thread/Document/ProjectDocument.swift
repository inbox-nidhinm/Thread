import AppKit
import Synchronization
import ThreadEditing
import ThreadExport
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

    /// It waits for a drag to end, which is one change until then, and for
    /// playback, which reads from the same disk.
    private func saveWhenIdle() {
        saveTimer = nil
        guard hasUnautosavedChanges else { return }
        guard !isChangingPlace, !editor.isPlaying, NSEvent.pressedMouseButtons == 0 else { return save(after: Self.saveDelay) }
        autosave(withImplicitCancellability: false) { [weak self] error in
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
        guard needsSaving else { return }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            autosave(withImplicitCancellability: false) { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    /// Reads stay on the main thread, where the store lives.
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

    /// Its tab is gone, and it goes once it is saved. Opened again meanwhile,
    /// it is read from disk after that (`DocumentController`), as its editor
    /// is closed already.
    private(set) var isClosing = false
    private var afterClosing: [() -> Void] = []

    func whenClosed(_ then: @escaping () -> Void) { afterClosing.append(then) }

    override func close() {
        super.close()
        let waiting = afterClosing
        afterClosing = []
        for then in waiting { then() }
    }

    /// Saves whatever is not saved yet, then closes and runs `then`. If the
    /// save fails, asks whether to close anyway.
    func closeAfterSaving(then: @escaping () -> Void) {
        isClosing = true
        guard needsSaving else {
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
        var project = try ProjectFormat.decode(data)
        // Empty tracks above the first two are not kept from one opening to
        // the next.
        for i in project.sequences.indices { project.sequences[i].removeEmptyTracks() }
        let opened = project
        MainActor.assumeIsolated {
            store.reset(to: opened)
            onDisk = store.project
        }
    }

    // MARK: Writing

    /// A save is written on a background thread: on the main one it held the
    /// app for up to 135 ms, a second after every edit (22 December 2026).
    nonisolated override func canAsynchronouslyWrite(to url: URL, ofType typeName: String,
                                                     for saveOperation: NSDocument.SaveOperationType) -> Bool { true }

    /// What one save writes, taken on the main thread as the save starts, so
    /// the writing needs nothing more from there.
    private nonisolated struct Saving: Sendable {
        var project: Project
        /// The package as it is on disk, whose other contents are kept.
        var package: URL?
        /// The frame Home shows; nil with no picture on the timeline.
        var still: SequenceStill?
    }

    /// The copy taken for the latest save to start, and the one being
    /// written: set on the main thread, read on the one that writes.
    private nonisolated struct Saves: Sendable {
        var next: Saving?
        var writing: Saving?
    }
    private nonisolated let saves = Mutex(Saves())

    /// Every save starts here, on the main thread: `NSDocument` asks how far
    /// the changes have got, to count the document as saved up to there
    /// afterwards. The project is copied at that moment (it is a value, so
    /// this costs nothing), so an edit made while the save is being written
    /// leaves the project edited, and goes with the next save.
    override func changeCountToken(for saveOperation: NSDocument.SaveOperationType) -> Any {
        let saving = Saving(project: store.project, package: fileURL, still: Thumbnail.still(of: store.project, at: fileURL))
        saves.withLock { $0.next = saving }
        editedSinceSave = false
        return super.changeCountToken(for: saveOperation)
    }

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        editedSinceSave = true
        super.updateChangeCount(change)
    }

    /// Whether anything has changed since the last save started.
    private var editedSinceSave = false
    /// The project as its file has it.
    private var onDisk: Project?

    /// Whether anything is not in the file yet. AppKit counts an edit a turn
    /// of the run loop after it is made, so one made this moment is found by
    /// comparing, and counted here.
    private var needsSaving: Bool {
        if hasUnautosavedChanges || isDocumentEdited { return true }
        guard savesUnderWay == 0, store.project != onDisk else { return false }
        updateChangeCount(.changeDone)
        return true
    }
    private var savesUnderWay = 0
    private var afterSaves: [() -> Void] = []
    /// Why the last save to finish failed, if it did.
    private(set) var saveError: Error?

    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        savesUnderWay += 1
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            completionHandler(error)
            guard let self else { return }
            saveError = error
            if error != nil { editedSinceSave = true } else { onDisk = saves.withLock { $0.next?.project } }
            if error != nil { drawn.withLock { $0 = nil } }
            savesUnderWay -= 1
            // Home, gone back to before the save was written, shows it.
            if error == nil, OpenProjects.shared.active == nil { HomeWindowController.shared.library.refresh() }
            guard savesUnderWay == 0 else { return }
            saves.withLock { $0.next = nil }
            let waiting = afterSaves
            afterSaves = []
            for then in waiting { then() }
        }
    }

    /// Saves what is not saved yet, waits for any save still being written,
    /// then calls `then`. Quitting goes through here: a save carries on after
    /// the call that started it, and an app gone at once would lose it.
    func whenSaved(_ then: @escaping () -> Void) {
        let settled = { [weak self] in
            guard let self, savesUnderWay > 0 else { return then() }
            afterSaves.append(then)
        }
        // A save being written that holds every change is only waited for.
        if savesUnderWay > 0 {
            guard editedSinceSave || saves.withLock({ $0.next?.project }) != store.project else { return settled() }
            updateChangeCount(.changeDone)
        } else {
            guard needsSaving else { return settled() }
        }
        autosave(withImplicitCancellability: false) { _ in settled() }
    }

    /// The same, to be awaited.
    func settled() async {
        await withCheckedContinuation { done in whenSaved { done.resume() } }
    }

    nonisolated override func write(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
                                    originalContentsURL: URL?) throws {
        var saving = try savingNow()
        // Where the package is now, should it have been renamed since.
        if let originalContentsURL { saving.package = originalContentsURL }
        saves.withLock { $0.writing = saving }
        defer { saves.withLock { $0.writing = nil } }
        // The main thread waits for the save until here. Nothing below needs it.
        if !Thread.isMainThread { unblockUserInteraction() }
        try super.write(to: url, ofType: typeName, for: saveOperation, originalContentsURL: originalContentsURL)
    }

    /// The copy the save being written works from. On the main thread (a save
    /// `NSDocument` chose to write there) one is taken now if none was.
    private nonisolated func savingNow() throws -> Saving {
        if let saving = saves.withLock({ $0.writing ?? $0.next }) { return saving }
        guard Thread.isMainThread else { throw ProjectFileError.unreadable }
        return MainActor.assumeIsolated {
            Saving(project: store.project, package: fileURL, still: Thumbnail.still(of: store.project, at: fileURL))
        }
    }

    nonisolated override func fileWrapper(ofType typeName: String) throws -> FileWrapper {
        let saving = try savingNow()
        let data = try ProjectFormat.encode(saving.project)
        // Keep whatever else is in the package as it is, replacing only the
        // project file and the versions. A package that is there but cannot
        // be read fails the save: writing on would drop its versions.
        let package = FileWrapper(directoryWithFileWrappers: [:])
        var versions: [ProjectVersion: FileWrapper] = [:]
        var before: FileWrapper?, thumbnail: FileWrapper?
        if let url = saving.package, FileManager.default.fileExists(atPath: url.path) {
            let children = try FileWrapper(url: url, options: .immediate).fileWrappers ?? [:]
            before = children[ProjectFormat.projectFileName]
            thumbnail = children[ProjectFormat.thumbnailFileName]
            for (name, child) in children[ProjectVersion.folderName]?.fileWrappers ?? [:] {
                if let version = ProjectVersion(fileName: name) { versions[version] = child }
            }
            // Read from disk they have their names; naming one again, while it
            // is still in the package it was read from, throws.
            for (name, child) in children where name != ProjectFormat.projectFileName && name != ProjectVersion.folderName
                && name != ProjectFormat.thumbnailFileName {
                package.addFileWrapper(child)
            }
        }
        if let picture = picture(of: saving.still, before: thumbnail) { package.addFileWrapper(picture) }
        let file = FileWrapper(regularFileWithContents: data)
        file.preferredFilename = ProjectFormat.projectFileName
        package.addFileWrapper(file)
        let had = Set(versions.keys), newest = versions.max { $0.key.date < $1.key.date }?.value.regularFileContents
        let old = before?.regularFileContents
        let oldDate = before?.fileAttributes[FileAttributeKey.modificationDate.rawValue] as? Date
        let (added, gone) = try versionChanges(had: had, newest: newest, before: old, on: oldDate, saving: data)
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

    // MARK: The picture on Home

    /// What the picture in the package shows, once a save here has drawn it.
    private nonisolated let drawn = Mutex<SequenceStill.Content?>(nil)

    /// The picture to save: the one in the package while the frame it shows
    /// is as it was, else drawn again. A frame that cannot be drawn (a file
    /// is missing, or slow to come) keeps the old one, and the next save
    /// tries again. Nothing on the timeline: no picture.
    private nonisolated func picture(of still: SequenceStill?, before: FileWrapper?) -> FileWrapper? {
        guard let still else {
            drawn.withLock { $0 = nil }
            return nil
        }
        if before != nil, drawn.withLock({ $0 }) == still.content { return before }
        guard let png = Thumbnail.png(of: still) else { return before }
        drawn.withLock { $0 = still.content }
        let file = FileWrapper(regularFileWithContents: png)
        file.preferredFilename = ProjectFormat.thumbnailFileName
        return file
    }

    // MARK: Versions

    /// Versions on their way into the package, and when one was last kept
    /// without being asked for. Behind a lock: added to on the main thread,
    /// and read on the one that writes.
    private nonisolated struct Keeping: Sendable {
        /// Each stays here until a save finds it in the package, so a failed
        /// save loses none.
        var toKeep: [ProjectVersion: Project] = [:]
        var packed: [ProjectVersion: Data] = [:]
        var last: Date?
    }
    private nonisolated let keeping = Mutex(Keeping())

    /// What a save adds to the package's versions, and the old ones it lets
    /// go. Every ten minutes at most, the project as it was before this save
    /// is kept: the first save after opening keeps it as it was left. One
    /// save is written at a time, so only `keepVersion` can come between.
    private nonisolated func versionChanges(had: Set<ProjectVersion>, newest: Data?, before: Data?, on date: Date?,
                                            saving data: Data) throws -> (added: [ProjectVersion: Data], gone: Set<ProjectVersion>) {
        let now = Date()
        var state = keeping.withLock { state in
            state.toKeep = state.toKeep.filter { !had.contains($0.key) }
            state.packed = state.packed.filter { !had.contains($0.key) }
            return state
        }
        for (version, project) in state.toKeep where state.packed[version] == nil {
            state.packed[version] = try ProjectVersion.pack(ProjectFormat.encode(project))
        }
        if state.last.map({ now.timeIntervalSince($0) >= ProjectVersion.interval }) ?? true,
           let before, before != data, (try? ProjectFormat.decode(before))?.isBlank == false,
           let packed = try? ProjectVersion.pack(before) {
            if newest != packed { state.packed[ProjectVersion(date: date ?? now, isKept: false)] = packed }
            state.last = now
        }
        let packed = state.packed, last = state.last
        keeping.withLock {
            $0.packed.merge(packed) { known, _ in known }
            $0.last = last
        }
        return (packed, ProjectVersion.thinned(Array(had.union(packed.keys)), now: now))
    }

    /// Keeps the project as it is now, and saves.
    func keepVersion(asked: Bool) {
        let version = ProjectVersion(date: Date(), isKept: asked), project = store.project
        keeping.withLock { $0.toKeep[version] = project }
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
