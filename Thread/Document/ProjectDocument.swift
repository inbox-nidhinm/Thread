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
        editor.refreshMissing()
    }

    /// The file was renamed or moved, from Home, the title or the Finder:
    /// the tab and the title read the name again.
    nonisolated override var fileURL: URL? {
        didSet { if fileURL != oldValue { Task { @MainActor in OpenProjects.shared.noteRenamed() } } }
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
        // project file.
        let package = FileWrapper(directoryWithFileWrappers: [:])
        if let url, let existing = try? FileWrapper(url: url, options: .immediate), let children = existing.fileWrappers {
            for (name, child) in children where name != ProjectFormat.projectFileName {
                child.preferredFilename = name
                package.addFileWrapper(child)
            }
        }
        let file = FileWrapper(regularFileWithContents: data)
        file.preferredFilename = ProjectFormat.projectFileName
        package.addFileWrapper(file)
        return package
    }

    /// Errors show as sheets on the one window, where captures see them.
    override func presentError(_ error: Error) -> Bool {
        presentError(error, modalFor: MainWindow.window, delegate: nil, didPresent: nil, contextInfo: nil)
        return false
    }
}
