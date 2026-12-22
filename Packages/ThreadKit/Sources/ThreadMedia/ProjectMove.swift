import Foundation
import ThreadModel

/// Moving a project's folder to another disk: copied whole under a hidden
/// name first, so the original stays as it is until the copy is complete.
/// On the same disk a move is instant and needs none of this.
public enum ProjectMove {
    public static func onSameDisk(_ a: URL, _ b: URL) -> Bool {
        func disk(_ url: URL) -> NSObject? {
            var url = url
            url.removeAllCachedResourceValues()
            return (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        guard let first = disk(a), let second = disk(b) else { return false }
        return first == second
    }

    /// Copies `container` into `directory` as a hidden folder, telling
    /// `progress` how much is done (0 to 1) twice a second, and returns the
    /// copy. One that fails is taken away again.
    public static func stage(_ container: URL, in directory: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> URL {
        let fm = FileManager.default
        let copy = directory.appending(path: ".\(container.lastPathComponent).moving", directoryHint: .isDirectory)
        // One left by a quit halfway.
        if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
        let whole = size(of: container)
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { if whole > 0 { progress(min(Double(size(of: copy)) / Double(whole), 1)) } }
        timer.resume()
        defer { timer.cancel() }
        do {
            try fm.copyItem(at: container, to: copy)
        } catch {
            try? fm.removeItem(at: copy)
            throw error
        }
        return copy
    }

    /// The bytes in every file of a folder.
    static func size(of folder: URL) -> Int64 {
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { sum, file in
            sum + Int64((try? (file as? URL)?.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }

    /// The linked files that were inside the project's folder, pointed at
    /// where they are now. A bookmark cannot follow a file to another disk.
    public static func relinked(_ media: [MediaAsset], from old: URL, to new: URL) -> [MediaAsset] {
        let before = MediaPlacement(projectFolder: old)
        return media.compactMap { asset in
            guard case .linked(let file) = asset.storage,
                  let relative = before.relativePath(of: URL(filePath: file.path)) else { return nil }
            let now = new.appending(path: relative, directoryHint: .notDirectory)
            guard FileManager.default.fileExists(atPath: now.path) else { return nil }
            var moved = asset
            moved.storage = MediaPlacement.link(now)
            return moved
        }
    }
}
