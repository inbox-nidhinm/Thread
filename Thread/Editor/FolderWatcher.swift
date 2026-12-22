import CoreServices
import Foundation

/// Says when anything inside some folders changes on disk, a fifth of a
/// second after it does. Watching costs nothing while nothing changes.
@MainActor
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private(set) var paths: Set<String> = []
    private let changed: @MainActor () -> Void
    private static let latency = 0.2

    init(changed: @escaping @MainActor () -> Void) { self.changed = changed }

    isolated deinit { stop() }

    func watch(_ paths: Set<String>) {
        guard paths != self.paths else { return }
        stop()
        self.paths = paths
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
                                           copyDescription: nil)
        // Paths, not open files: a project saved by putting a new folder in
        // the old one's place is still watched.
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }, &context, Array(paths) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    func stop() {
        paths = []
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
