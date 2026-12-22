import Foundation
import ThreadModel

/// Where a project keeps its media, and finding a file again.
///
/// A project's folder is the folder its `.thread` file is saved in. Copies
/// go into `Media/Video`, `Media/Audio` and `Media/Images` there, and are
/// recorded by their path relative to that folder.
public struct MediaPlacement: Sendable {
    public let projectFolder: URL

    public init(projectFolder: URL) {
        self.projectFolder = projectFolder.standardizedFileURL
    }

    /// The placement for a project saved at this `.thread` file.
    public init(projectFile: URL) {
        self.init(projectFolder: projectFile.deletingLastPathComponent())
    }

    public static let mediaFolderName = "Media"

    public func folder(for kind: MediaKind) -> URL {
        projectFolder.appending(path: Self.mediaFolderName, directoryHint: .isDirectory)
            .appending(path: kind.folderName, directoryHint: .isDirectory)
    }

    /// The file a media asset is in now, or nil when it cannot be found.
    /// A linked file that has moved is found through its bookmark.
    public func url(for storage: MediaStorage, fileManager: FileManager = .default) -> URL? {
        switch storage {
        case .copied(let relative):
            let url = projectFolder.appending(path: relative, directoryHint: .notDirectory)
            return fileManager.fileExists(atPath: url.path) ? url : nil
        case .linked(let file):
            if fileManager.fileExists(atPath: file.path) { return URL(filePath: file.path) }
            if let bookmark = file.bookmark {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
                   fileManager.fileExists(atPath: url.path) {
                    return url
                }
            }
            return nil
        }
    }

    /// How a file left where it is is recorded.
    public static func link(_ url: URL) -> MediaStorage {
        let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        return .linked(LinkedFile(path: url.standardizedFileURL.path, bookmark: bookmark))
    }

    /// Copies a file into the project folder's folder for its kind and
    /// returns how it is recorded. A file already inside the project folder
    /// is not copied again. Where a file of the same name is already there,
    /// the same file is used as it is, and a different one gets the next free
    /// name, as the Finder names copies (`Beach 2.mov`).
    public func copyIntoProject(_ url: URL, kind: MediaKind, fingerprint: MediaFingerprint, fileManager: FileManager = .default) throws -> MediaStorage {
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        if let relative = relativePath(of: source) { return .copied(relativePath: relative) }

        let folder = folder(for: kind)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = source.lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var number = 1
        while true {
            let candidateName = number == 1 ? name : (ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            let candidate = folder.appending(path: candidateName, directoryHint: .notDirectory)
            if fileManager.fileExists(atPath: candidate.path) {
                if (try? Fingerprint.of(candidate)) == fingerprint {
                    return .copied(relativePath: relativePath(of: candidate)!)
                }
                number += 1
                continue
            }
            // On the same APFS disk this is a clone: instant, and it takes no
            // space until one of the two files changes.
            try fileManager.copyItem(at: source, to: candidate)
            return .copied(relativePath: relativePath(of: candidate)!)
        }
    }

    /// A file's path relative to the project folder, when it is inside it.
    public func relativePath(of url: URL) -> String? {
        let folder = projectFolder.resolvingSymlinksInPath().path
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }
}
