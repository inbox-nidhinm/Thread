import AppKit
import ThreadModel

/// Draws the pictures of projects that have none: those last saved before
/// Thread drew them (23 December 2026). After Twine's.
///
/// Nothing is opened: each project's file is read and its frame drawn in the
/// background, and only `thumbnail.png` in its package is written, with the
/// project's own date, so Last edited keeps its order.
extension Library {
    func drawMissingThumbnails() {
        let wanting = items.filter { $0.thumbnail == nil && !triedThumbnails.contains($0.triedKey) }
        guard !wanting.isEmpty else { return }
        for item in wanting { triedThumbnails.insert(item.triedKey) }
        Task {
            var changed = false
            for item in wanting {
                let file = item.url.appendingPathComponent(ProjectFormat.projectFileName), url = item.url
                let png = await Task.detached(priority: .utility) { () -> Data? in
                    guard let data = try? Data(contentsOf: file), let project = try? ProjectFormat.decode(data) else { return nil }
                    return Thumbnail.still(of: project, at: url).flatMap(Thumbnail.png)
                }.value
                // One opened or saved meanwhile gets its picture from its
                // own save: writing in its package would look to it like
                // another app's change.
                guard let png, NSDocumentController.shared.document(for: url) == nil, Self.date(file) == item.modified else { continue }
                let picture = url.appendingPathComponent(ProjectFormat.thumbnailFileName)
                guard (try? png.write(to: picture, options: .atomic)) != nil else { continue }
                try? FileManager.default.setAttributes([.modificationDate: item.modified], ofItemAtPath: picture.path)
                forget(url)
                changed = true
            }
            if changed { refresh() }
        }
    }

    private static func date(_ url: URL) -> Date? {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

private extension Library.Item {
    /// Tried once a launch for each save.
    var triedKey: String { "\(modified.timeIntervalSinceReferenceDate) \(url.path)" }
}
