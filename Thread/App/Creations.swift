import AppKit
import ThreadModel

/// The projects folder (`~/Documents/Thread Projects`), where every project
/// lives and the home screen reads, as Twine's `Twine Creations` is.
///
/// Each project has a folder of its own, named as it is (`Trip/Trip.thread`),
/// because media copied into a project sit beside its file, in
/// `Trip/Media/Video` and the rest. A Home folder (the user's grouping) is
/// any other folder, one level down, holding project folders.
///
/// A new project is written here the moment it is made, with a name and no
/// dialog, and saves itself from then on.
enum Creations {
    static var folder: URL {
        // The test copy is pointed somewhere else, so it never touches the
        // projects in use.
        if let override = ProcessInfo.processInfo.environment["THREAD_PROJECTS"] {
            return URL(fileURLWithPath: override, isDirectory: true).standardizedFileURL
        }
        if let path = UserDefaults.standard.string(forKey: folderKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
        return defaultFolder
    }

    /// Thread's own Trash, hidden inside the projects folder.
    static var trashFolder: URL {
        folder.appendingPathComponent(".Thread Trash", isDirectory: true)
    }

    static var defaultFolder: URL {
        URL.documentsDirectory.appendingPathComponent("Thread Projects", isDirectory: true).standardizedFileURL
    }

    private static let folderKey = "projectsFolder"

    /// Kept as a plain path, since the app is not sandboxed. Projects already
    /// made stay where they are (`Library.keepProjects(in:)`).
    static func setFolder(_ url: URL) {
        UserDefaults.standard.set(url.standardizedFileURL.path, forKey: folderKey)
        try? ensureFolder()
    }

    /// Asks for a folder on the window, and hands back the one picked.
    static func chooseFolder(for window: NSWindow, then done: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where should Thread keep your projects?"
        panel.directoryURL = folder.deletingLastPathComponent()
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { done(url) }
        }
    }

    static func ensureFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: What is a project

    static func isProjectFile(_ url: URL) -> Bool { url.pathExtension == ProjectFormat.fileExtension }

    /// The project file a project folder holds: the one named as the folder,
    /// or failing that the only one in it.
    static func projectFile(inFolder url: URL) -> URL? {
        let named = url.appendingPathComponent(url.lastPathComponent).appendingPathExtension(ProjectFormat.fileExtension)
        if FileManager.default.fileExists(atPath: named.path) { return named.standardizedFileURL }
        let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        let projects = inside.filter(isProjectFile)
        return projects.count == 1 ? projects[0].standardizedFileURL : nil
    }

    /// What moves, renames and goes to the Trash with a project: its folder
    /// when it has one of its own, else the file alone.
    static func container(of projectFile: URL) -> URL {
        let parent = projectFile.deletingLastPathComponent()
        if parent.lastPathComponent == projectFile.deletingPathExtension().lastPathComponent {
            return parent.standardizedFileURL
        }
        return projectFile.standardizedFileURL
    }

    /// Whether Home finds a project kept in `directory` by itself: the
    /// projects folder, or a folder in it.
    static func holds(_ directory: URL) -> Bool {
        let directory = directory.standardizedFileURL
        return directory.path == folder.path || directory.deletingLastPathComponent().standardizedFileURL.path == folder.path
    }

    // MARK: Making one

    /// Writes an empty project, as Settings has new ones start, as `Name/Name.thread`, the first of
    /// `Untitled`, `Untitled 2` free in `directory`, and returns its file.
    static func makeProject(named base: String = "Untitled", in directory: URL? = nil) throws -> URL {
        try ensureFolder()
        let parent = directory ?? folder
        let name = freeName(base, in: parent)
        let container = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: false)
        let file = container.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension)
        try write(AppSettings.shared.newProject, to: file)
        return file.standardizedFileURL
    }

    /// The first of `base`, `base 2`, `base 3` that no file or folder in
    /// `directory` is called.
    static func freeName(_ base: String, in directory: URL) -> String {
        let fm = FileManager.default
        var n = 1
        while true {
            let name = n == 1 ? base : "\(base) \(n)"
            let taken = fm.fileExists(atPath: directory.appendingPathComponent(name).path)
                || fm.fileExists(atPath: directory.appendingPathComponent(name).appendingPathExtension(ProjectFormat.fileExtension).path)
            if !taken { return name }
            n += 1
        }
    }

    /// The package layout, written directly, for a project that is not open.
    static func write(_ project: Project, to url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try ProjectFormat.encode(project).write(to: url.appendingPathComponent(ProjectFormat.projectFileName), options: .atomic)
    }

    // MARK: Moving files an open project may be using

    /// Moves a file or folder so that an open project inside it follows:
    /// `NSDocument` is told of a coordinated move and keeps its file.
    nonisolated static func coordinatedMove(_ from: URL, to: URL) throws {
        var failure: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: from, options: .forMoving,
                                                         writingItemAt: to, options: .forReplacing,
                                                         error: &coordinationError) { source, target in
            do {
                try FileManager.default.moveItem(at: source, to: target)
            } catch {
                failure = error
            }
        }
        if let error = coordinationError ?? failure { throw error }
    }
}
