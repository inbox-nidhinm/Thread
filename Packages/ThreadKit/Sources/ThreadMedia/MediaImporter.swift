import Foundation
import ThreadModel

/// What an import made of the files it was given.
public struct ImportResult: Sendable {
    /// New media to add to the project.
    public var added: [MediaAsset] = []
    /// Files already in the project (the same fingerprint), by name.
    public var alreadyThere: [String] = []
    /// Files that could not be imported, with why.
    public var failed: [(name: String, reason: String)] = []

    public init() {}
}

/// What copying a project's linked files into its folder did.
public struct CollectResult: Sendable {
    /// The media whose storage changed, to apply to the project.
    public var updated: [MediaAsset] = []
    /// Names of files that could not be found or copied.
    public var failed: [(name: String, reason: String)] = []

    public init() {}
}

/// Reads files into media assets, off the main thread: their kind and facts,
/// their fingerprints, and, when the project copies media, their copies.
public enum MediaImporter {
    /// Files inside folders are imported too, in name order.
    public static func expand(_ urls: [URL], fileManager: FileManager = .default) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isFolder: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isFolder) else { return [] }
            guard isFolder.boolValue, url.pathExtension != ProjectFormat.fileExtension else { return [url] }
            let items = fileManager.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (items?.compactMap { $0 as? URL } ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
    }

    public static func prepare(_ urls: [URL], existing: [MediaAsset], mode: MediaFilesMode, placement: MediaPlacement) async -> ImportResult {
        var result = ImportResult()
        var known = Set(existing.map(\.fingerprint))
        for url in expand(urls) {
            let name = url.lastPathComponent
            guard MediaProbe.kind(of: url) != nil else {
                // Loose files in a dropped folder that are not media are
                // passed over quietly; a file chosen on its own says why.
                if urls.contains(url) { result.failed.append((name, "Not a video, sound or picture Thread can read.")) }
                continue
            }
            do {
                let fingerprint = try Fingerprint.of(url)
                if known.contains(fingerprint) {
                    result.alreadyThere.append(name)
                    continue
                }
                let (kind, info) = try await MediaProbe.info(of: url)
                let storage: MediaStorage = switch mode {
                case .leaveInPlace: MediaPlacement.link(url)
                case .copyIntoProject: try placement.copyIntoProject(url, kind: kind, fingerprint: fingerprint)
                }
                result.added.append(MediaAsset(kind: kind, name: name, storage: storage, originalPath: url.standardizedFileURL.path, fingerprint: fingerprint, info: info))
                known.insert(fingerprint)
            } catch {
                result.failed.append((name, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
            }
        }
        return result
    }

    /// Copies every file that is not there yet to where the project keeps its
    /// media, for when copying is turned on or that place changes.
    public static func collect(_ media: [MediaAsset], placement: MediaPlacement) async -> CollectResult {
        var result = CollectResult()
        for var asset in media where !placement.isCollected(asset.storage) {
            guard let url = placement.url(for: asset.storage) else {
                result.failed.append((asset.name, "The file could not be found."))
                continue
            }
            do {
                asset.storage = try placement.copyIntoProject(url, kind: asset.kind, fingerprint: asset.fingerprint)
                result.updated.append(asset)
            } catch {
                result.failed.append((asset.name, error.localizedDescription))
            }
        }
        return result
    }
}
