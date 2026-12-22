import AppKit
import Observation
import ThreadMedia
import ThreadModel
import ThreadPlayback

/// Every proxy on this Mac, and the making of them: one at a time, in the
/// background, for the projects that are open. They sit in Thread's caches
/// folder, since any of them can be made again from its original.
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
        let name: String
        let source: URL
    }

    private var ready = Set<String>()
    private var failed = Set<String>()
    private var current: String?
    /// What each open project wants, in its library's order.
    private var wanted: [UUID: [Wanted]] = [:]
    @ObservationIgnored private var job: ProxyJob?
    @ObservationIgnored private var holders = Set<UUID>()

    private let folder = URL.cachesDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "com.nidhin.thread", directoryHint: .isDirectory)
        .appending(path: "Proxies", directoryHint: .isDirectory)

    private init() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            // One left half made by a quit or a crash.
            if file.lastPathComponent.hasSuffix(".partial.mov") {
                try? FileManager.default.removeItem(at: file)
            } else {
                ready.insert(file.lastPathComponent)
            }
        }
    }

    // MARK: Asking

    /// The file's proxy, when the viewer is to use one and it is made.
    /// macOS may clear the caches folder when the disk is full, so it is
    /// looked for each time.
    func url(for asset: MediaAsset) -> URL? {
        guard isOn else { return nil }
        let name = Proxy.fileName(for: asset.fingerprint)
        guard ready.contains(name) else { return nil }
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func state(of asset: MediaAsset) -> State {
        let name = Proxy.fileName(for: asset.fingerprint)
        if ready.contains(name) { return .ready }
        guard isOn else { return .none }
        if current == name { return .making }
        if failed.contains(name) { return .failed }
        return wanted.values.contains { $0.contains { $0.name == name } } ? .waiting : .none
    }

    /// How many of a project's proxies are made, of how many; nil when
    /// none are left to make.
    func making(for project: UUID) -> (done: Int, of: Int)? {
        guard isOn, let files = wanted[project] else { return nil }
        let left = files.filter { !ready.contains($0.name) && !failed.contains($0.name) }.count
        return left == 0 ? nil : (files.count - left, files.count)
    }

    // MARK: Wanting

    /// The files an open project has now; an empty list as it closes.
    func want(_ files: [(asset: MediaAsset, url: URL)], for project: UUID) {
        var seen = Set<String>()
        wanted[project] = files.filter { Proxy.helps($0.asset) }
            .map { Wanted(name: Proxy.fileName(for: $0.asset.fingerprint), source: $0.url) }
            .filter { seen.insert($0.name).inserted }
        if files.isEmpty {
            wanted[project] = nil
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
            if !isOn || !all.contains(where: { $0.name == current }) { job?.stop() }
            return
        }
        guard isOn, let file = all.first(where: { !ready.contains($0.name) && !failed.contains($0.name) }) else { return }
        let job = ProxyJob()
        job.hold(!holders.isEmpty)
        self.job = job
        current = file.name
        progress = 0
        let destination = folder.appending(path: file.name, directoryHint: .notDirectory)
        Task.detached(priority: .utility) {
            var error: Error?
            do {
                try await job.make(from: file.source, to: destination) { done in
                    Task { @MainActor in
                        let library = ProxyLibrary.shared
                        if library.job === job { library.progress = done }
                    }
                }
            } catch let thrown {
                error = thrown
            }
            let failure = error
            await MainActor.run { ProxyLibrary.shared.ended(file.name, at: destination, failure) }
        }
    }

    private func ended(_ name: String, at url: URL, _ error: Error?) {
        current = nil
        job = nil
        if error == nil {
            ready.insert(name)
            FrameCache.shared.forget(url)
            version += 1
        } else if error as? ProxyError != .cancelled {
            failed.insert(name)
        }
        next()
    }
}
