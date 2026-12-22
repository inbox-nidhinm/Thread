import Foundation
import ThreadModel

/// The folders a project keeps what it makes in: proxies, and the cache of
/// pictures and waveforms.
public enum ProjectFolders {
    /// The folder for files called `name` ("Proxies", "Cache"): in Thread's
    /// own folder, beside the project's media, or in a chosen folder, where
    /// it says whose it is. Nil when the chosen folder is not there, as on a
    /// disk that is not plugged in.
    public static func folder(_ location: FileLocation, _ name: String, project: URL?, standard: URL) -> URL? {
        switch location {
        case .standard: standard.appending(path: name, directoryHint: .isDirectory)
        case .project: project?.appending(path: name, directoryHint: .isDirectory)
        case .folder(let chosen): find(chosen)?.appending(path: "Thread \(name)", directoryHint: .isDirectory)
        }
    }

    /// A chosen folder, found through its bookmark once it has moved.
    public static func find(_ chosen: LinkedFile) -> URL? {
        let url = URL(filePath: chosen.path, directoryHint: .isDirectory)
        if isFolder(url) { return url }
        var stale = false
        guard let bookmark = chosen.bookmark,
              let moved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
              isFolder(moved) else { return nil }
        return moved
    }

    /// How a chosen folder is recorded.
    public static func choose(_ url: URL) -> FileLocation {
        let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        return .folder(LinkedFile(path: url.standardizedFileURL.path, bookmark: bookmark))
    }

    /// Makes `folder` when it is not there, but never the one it sits in: a
    /// project renamed or a disk unplugged meanwhile must not leave an empty
    /// folder where it was.
    public static func make(_ folder: URL) throws {
        guard !isFolder(folder) else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            // Made meanwhile by another reading.
            guard isFolder(folder) else { throw error }
        }
    }

    static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    /// Puts a file that can be made again in a second place: copied, or
    /// moved when nothing else uses it where it is. It arrives whole or not
    /// at all.
    public static func bring(_ file: URL, to destination: URL, keeping: Bool) throws {
        let files = FileManager.default
        try make(destination.deletingLastPathComponent())
        let partial = destination.deletingPathExtension().appendingPathExtension("partial.\(destination.pathExtension)")
        try? files.removeItem(at: partial)
        do {
            try files.copyItem(at: file, to: partial)
            try files.moveItem(at: partial, to: destination)
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
        if !keeping { try? files.removeItem(at: file) }
    }
}
