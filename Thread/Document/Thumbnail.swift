import Foundation
import Synchronization
import ThreadExport
import ThreadMedia
import ThreadModel

/// The home screen's picture of a project: the frame chosen from the
/// playhead's menu, or the first with a picture, as an export draws it.
nonisolated enum Thumbnail {
    /// The longer side, in pixels, as Twine's: sharp on Home's cards.
    static let longSide = 640
    /// How long a save waits for it: a disk that does not answer must not
    /// hold up the project itself.
    private static let patience = 3.0

    /// The frame to draw for a project at `url`; nil with no picture on the
    /// timeline.
    static func still(of project: Project, at url: URL?) -> SequenceStill? {
        guard let url, let time = project.thumbnailMoment, let sequence = project.sequences.first else { return nil }
        let placement = MediaPlacement(projectFile: url, copies: project.settings.mediaLocation)
        return SequenceStill(sequence, at: time) { id in
            guard let asset = project.asset(id), let file = placement.url(for: asset.storage) else { return nil }
            return ExportMedia(url: file, kind: asset.kind, name: asset.name)
        }
    }

    /// Drawn on a thread of its own; nil if it cannot be, or not in time.
    static func png(of still: SequenceStill) -> Data? {
        let made = Made(), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let png = still.png(longSide: longSide)
            made.png.withLock { $0 = png }
            done.signal()
        }
        guard done.wait(timeout: .now() + patience) == .success else { return nil }
        return made.png.withLock { $0 }
    }

    private final class Made: Sendable {
        let png = Mutex<Data?>(nil)
    }
}
