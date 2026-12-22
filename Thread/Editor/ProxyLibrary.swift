import AppKit
import Observation
import ThreadMedia
import ThreadModel
import ThreadPlayback

/// Where a project's proxies are, and how large.
struct ProxyPlace: Equatable {
    let folder: URL
    let size: ProxySize

    func file(for asset: MediaAsset) -> URL {
        folder.appending(path: Proxy.fileName(for: asset.fingerprint, size: size), directoryHint: .notDirectory)
    }
}

/// Every proxy on this Mac, and the making of them: one at a time, in the
/// background, for the projects that are open. They sit in Thread's caches
/// folder, since any of them can be made again from its original, unless a
/// project keeps its own elsewhere (Project Settings).
///
/// One switch for the whole app (`isOn`): with it on, each open project's
/// videos get proxies and the viewer shows them as they come; off, the
/// viewer reads the originals and nothing is made. Proxies made stay.
@MainActor
@Observable
final class ProxyLibrary {
    static let shared = ProxyLibrary()

    enum State: Equatable {
        case none, waiting, making, ready, failed
    }

    private static let key = "useProxies"
    var isOn = UserDefaults.standard.bool(forKey: key) {
        didSet {
            guard isOn != oldValue else { return }
            UserDefaults.standard.set(isOn, forKey: Self.key)
            // Turned on again, a file that failed gets another try.
            if isOn { failed = [] }
            version += 1
            next()
        }
    }
    /// Raised whenever the viewer may have another file to read.
    private(set) var version = 0
    /// How much of the one being made is done, 0 to 1.
    private(set) var progress = 0.0

    private struct Wanted {
        /// The proxy, and what it is made from.
        let file: URL
        let source: URL
        let size: ProxySize
    }

    private var ready = Set<URL>()
    private var failed = Set<URL>()
    private var current: URL?
    /// What each open project wants, in its library's order.
    private var wanted: [UUID: [Wanted]] = [:]
    @ObservationIgnored private var job: ProxyJob?
    @ObservationIgnored private var holders = Set<UUID>()

    static let folderName = "Proxies"
    /// Each project's place, to see when it changes.
    @ObservationIgnored private var places: [UUID: ProxyPlace] = [:]

    private init() { look(in: ProjectFolders.standard.appending(path: Self.folderName, directoryHint: .isDirectory)) }

    /// Finds the proxies already in a folder.
    private func look(in folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var found = Set<URL>()
        for name in files where name.hasSuffix(".mov") {
            let file = folder.appending(path: name, directoryHint: .notDirectory)
            if !name.hasSuffix(".partial.mov") {
                found.insert(file)
            } else if current.map({ $0.deletingPathExtension().lastPathComponent + ".partial.mov" }) != name {
                // One left half made by a quit or a crash.
                try? FileManager.default.removeItem(at: file)
            }
        }
        let now = ready.filter { $0.deletingLastPathComponent().path != folder.path }.union(found)
        if now != ready { ready = now }
    }

    // MARK: Asking

    /// The file's proxy, when the viewer is to use one and it is made.
    /// macOS may clear the caches folder when the disk is full, so it is
    /// looked for each time.
    func url(for asset: MediaAsset, in place: ProxyPlace?) -> URL? {
        guard isOn, let url = place?.file(for: asset), ready.contains(url) else { return nil }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func state(of asset: MediaAsset, in place: ProxyPlace?) -> State {
        guard let file = place?.file(for: asset) else { return .none }
        if ready.contains(file) { return .ready }
        guard isOn else { return .none }
        if current == file { return .making }
        if failed.contains(file) { return .failed }
        return isWanted(file) ? .waiting : .none
    }

    private func isWanted(_ file: URL) -> Bool { wanted.values.contains { $0.contains { $0.file == file } } }

    /// How many of a project's proxies are made, of how many; nil when
    /// none are left to make.
    func making(for project: UUID) -> (done: Int, of: Int)? {
        guard isOn, let files = wanted[project] else { return nil }
        let left = files.filter { !ready.contains($0.file) && !failed.contains($0.file) }.count
        return left == 0 ? nil : (files.count - left, files.count)
    }

    // MARK: Wanting

    /// The files an open project has now, and where it keeps its proxies
    /// (nil while that folder is not there); an empty list as it closes.
    func want(_ files: [(asset: MediaAsset, url: URL)], in place: ProxyPlace?, for project: UUID) {
        if let place { look(in: place.folder) }
        var seen = Set<URL>()
        wanted[project] = place.map { place in
            files.filter { Proxy.helps($0.asset, size: place.size) }
                .map { Wanted(file: place.file(for: $0.asset), source: $0.url, size: place.size) }
                .filter { seen.insert($0.file).inserted }
        }
        if places[project] != place {
            places[project] = place
            // The viewer reads from there now.
            version += 1
        }
        if files.isEmpty {
            wanted[project] = nil
            places[project] = nil
            holders.remove(project)
            job?.hold(!holders.isEmpty)
        }
        next()
    }

    /// Making waits while a project plays, which needs the Mac's video
    /// decoder.
    func hold(_ held: Bool, for project: UUID) {
        if held { holders.insert(project) } else { holders.remove(project) }
        job?.hold(!holders.isEmpty)
    }

    // MARK: Making

    private func next() {
        let all = wanted.values.flatMap { $0 }
        if let current {
            // What is being made is no longer wanted: stopped, and this is
            // called again as it ends.
            if !isOn || !all.contains(where: { $0.file == current }) { job?.stop() }
            return
        }
        guard isOn, let file = all.first(where: { !ready.contains($0.file) && !failed.contains($0.file) }) else { return }
        let job = ProxyJob()
        job.hold(!holders.isEmpty)
        self.job = job
        current = file.file
        progress = 0
        // The same one in another place, as after the project's was changed:
        // brought from there, and left there only for a project still using it.
        let twin = ready.first { $0.lastPathComponent == file.file.lastPathComponent }
        let keeping = twin.map(isWanted) ?? true
        Task.detached(priority: .utility) {
            if let twin, (try? ProjectFolders.bring(twin, to: file.file, keeping: keeping)) != nil {
                await MainActor.run { ProxyLibrary.shared.ended(file.file, nil, moved: keeping ? nil : twin) }
                return
            }
            var error: Error?
            do {
                try await job.make(from: file.source, to: file.file, size: file.size) { done in
                    Task { @MainActor in
                        let library = ProxyLibrary.shared
                        if library.job === job { library.progress = done }
                    }
                }
            } catch let thrown {
                error = thrown
            }
            let failure = error
            await MainActor.run { ProxyLibrary.shared.ended(file.file, failure) }
        }
    }

    private func ended(_ url: URL, _ error: Error?, moved: URL? = nil) {
        current = nil
        job = nil
        if let moved { ready.remove(moved) }
        if error == nil {
            ready.insert(url)
            FrameCache.shared.forget(url)
            version += 1
        } else if error as? ProxyError != .cancelled {
            failed.insert(url)
        }
        next()
    }
}

extension ProjectFolders {
    /// Thread's own folder on this Mac for what can be made again, where
    /// macOS keeps such files.
    static let standard: URL = {
        let folder = URL.cachesDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "com.nidhin.thread", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
}
