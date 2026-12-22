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

    override func makeWindowControllers() {
        addWindowController(ProjectWindowController(document: self))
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

    override func close() {
        super.close()
        DispatchQueue.main.async { WelcomeWindowController.showIfNothingOpen() }
    }
}
