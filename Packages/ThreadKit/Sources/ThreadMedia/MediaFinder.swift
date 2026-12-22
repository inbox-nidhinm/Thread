import Foundation
import ThreadModel
import ThreadTwine

/// Finds a project's missing files again, by what is in them (their
/// fingerprints) and not by name: a renamed file is found, and another file
/// of the same name is never taken for it.
public enum MediaFinder {
    public struct Found: Sendable {
        /// The media found, each pointing at its file's new place.
        public var updated: [MediaAsset] = []
        /// Files found that could not be copied into the project.
        public var failed: [(name: String, reason: String)] = []

        public init() {}
    }

    /// Looks for `missing` in `folder` and every folder inside it.
    public static func find(_ missing: [MediaAsset], in folder: URL, mode: MediaFilesMode, placement: MediaPlacement) -> Found {
        // Only files of a size that is looked for are opened, so a folder of
        // thousands costs little more than listing it.
        var wanted = Dictionary(grouping: missing, by: \.fingerprint.byteCount)
        var found = Found()
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while !wanted.isEmpty, let url = items?.nextObject() as? URL {
            let isTwine = TwineProject.isProject(url)
            if isTwine { items?.skipDescendants() }
            let file = isTwine ? TwineProject.document(in: url) : url
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let size = values.fileSize.map(Int64.init), let looking = wanted[size],
                  let fingerprint = try? Fingerprint.of(url) else { continue }
            let same = looking.filter { $0.fingerprint == fingerprint }
            guard !same.isEmpty else { continue }
            let rest = looking.filter { $0.fingerprint != fingerprint }
            wanted[size] = rest.isEmpty ? nil : rest
            place(same, at: url, mode: mode, placement: placement, into: &found)
        }
        return found
    }

    /// Looks for `missing` where they would be if they had moved as `asset`
    /// did, to `url`: beside it, and in the same places around it (a whole
    /// disk or folder that moved, with its folders inside as they were).
    public static func findMoved(with asset: MediaAsset, to url: URL, missing: [MediaAsset], mode: MediaFilesMode, placement: MediaPlacement) -> Found {
        var found = Found()
        let was = path(of: asset, placement).pathComponents, now = url.standardizedFileURL.pathComponents
        // How much of the end of the two paths is the same.
        let same = zip(was.reversed(), now.reversed()).prefix { $0 == $1 }.count
        let oldRoot = was.dropLast(same), newRoot = now.dropLast(same)
        for other in missing where other.id != asset.id {
            let old = path(of: other, placement)
            var places = [url.deletingLastPathComponent().appending(path: old.lastPathComponent, directoryHint: .notDirectory)]
            if same > 0, old.pathComponents.starts(with: oldRoot) {
                let rest = old.pathComponents.dropFirst(oldRoot.count)
                places.append(URL(filePath: NSString.path(withComponents: Array(newRoot) + rest)))
            }
            if let place = places.first(where: { (try? Fingerprint.of($0)) == other.fingerprint }) {
                self.place([other], at: place, mode: mode, placement: placement, into: &found)
            }
        }
        return found
    }

    /// `asset` pointed at the file chosen for it: the same file in another
    /// place, or another file, whose facts and name it then takes. Its clips
    /// stay as they are.
    public static func replace(_ asset: MediaAsset, with url: URL, mode: MediaFilesMode, placement: MediaPlacement) async throws -> MediaAsset {
        let fingerprint = try Fingerprint.of(url)
        var asset = asset
        if fingerprint != asset.fingerprint {
            let (kind, info) = try await MediaProbe.info(of: url)
            guard kind == asset.kind else { throw MediaFinderError.otherKind }
            asset.info = info
            asset.fingerprint = fingerprint
            asset.name = url.lastPathComponent
        }
        try move(&asset, to: url, mode: mode, placement: placement)
        return asset
    }

    /// Where a file was last known to be.
    public static func path(of asset: MediaAsset, _ placement: MediaPlacement) -> URL {
        switch asset.storage {
        case .linked(let file): URL(filePath: file.path)
        case .copied(let relative): placement.projectFolder.appending(path: relative, directoryHint: .notDirectory)
        }
    }

    private static func place(_ assets: [MediaAsset], at url: URL, mode: MediaFilesMode, placement: MediaPlacement, into found: inout Found) {
        for var asset in assets {
            do {
                try move(&asset, to: url, mode: mode, placement: placement)
                found.updated.append(asset)
            } catch {
                found.failed.append((asset.name, error.localizedDescription))
            }
        }
    }

    private static func move(_ asset: inout MediaAsset, to url: URL, mode: MediaFilesMode, placement: MediaPlacement) throws {
        asset.originalPath = url.standardizedFileURL.path
        if mode == .copyIntoProject, asset.kind != .twine {
            asset.storage = try placement.copyIntoProject(url, kind: asset.kind, fingerprint: asset.fingerprint)
        } else if asset.storage.isCopied, let relative = placement.relativePath(of: url) {
            asset.storage = .copied(relativePath: relative)
        } else {
            asset.storage = MediaPlacement.link(url)
        }
    }
}

public enum MediaFinderError: LocalizedError {
    case otherKind

    public var errorDescription: String? { "It is not the same kind of file." }
}
