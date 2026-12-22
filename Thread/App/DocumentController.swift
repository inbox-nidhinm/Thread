import AppKit
import ThreadModel

/// Makes new projects on disk at once, each in a folder of its own under
/// `~/Documents/Thread Projects`, so a project is never unsaved and has a
/// folder for its copied media from the start.
final class DocumentController: NSDocumentController {
    static let projectsFolder = URL.documentsDirectory.appending(path: "Thread Projects", directoryHint: .isDirectory)

    override func newDocument(_ sender: Any?) {
        do {
            let url = try Self.makeProject()
            openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Writes an empty project as `Untitled N/Untitled N.thread`, the first
    /// number whose folder is free, and returns its file.
    static func makeProject(in parent: URL = projectsFolder, fileManager: FileManager = .default) throws -> URL {
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        var number = 1
        while fileManager.fileExists(atPath: parent.appending(path: "Untitled \(number)").path) { number += 1 }
        let name = "Untitled \(number)"
        let folder = parent.appending(path: name, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appending(path: "\(name).\(ProjectFormat.fileExtension)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: file, withIntermediateDirectories: false)
        try ProjectFormat.encode(Project()).write(to: file.appending(path: ProjectFormat.projectFileName))
        return file
    }
}
