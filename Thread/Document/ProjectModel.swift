import AppKit
import Observation
import ThreadEditing
import ThreadMedia
import ThreadModel

/// What a project window shows beyond the project itself: the work under
/// way, notices, which files are missing, the selection.
@MainActor
@Observable
final class ProjectModel {
    let store: ProjectStore
    @ObservationIgnored weak var document: ProjectDocument?

    /// What is being done in the background, such as "Importing 3 files",
    /// or nil.
    var work: String?
    /// The last thing worth telling: what was skipped or failed.
    var notice: String?
    var selection = Set<UUID>()
    /// Media whose file cannot be found, worked out after each change.
    private(set) var missing = Set<UUID>()

    init(document: ProjectDocument) {
        self.document = document
        self.store = document.store
        store.didChange = { [weak self] in self?.refreshMissing() }
        refreshMissing()
    }

    var project: Project { store.project }

    var placement: MediaPlacement? { document?.fileURL.map { MediaPlacement(projectFile: $0) } }

    /// The project's name, without `.thread`, whatever the Finder's setting
    /// for showing extensions.
    var name: String { document?.fileURL?.deletingPathExtension().lastPathComponent ?? document?.displayName ?? "" }

    func refreshMissing() {
        guard let placement else { return }
        let media = project.media
        // Resolving bookmarks can take a moment for files on other disks.
        Task.detached {
            let gone = Set(media.filter { placement.url(for: $0.storage) == nil }.map(\.id))
            await MainActor.run { [weak self] in if self?.missing != gone { self?.missing = gone } }
        }
    }

    func url(of asset: MediaAsset) -> URL? { placement?.url(for: asset.storage) }

    // MARK: Importing

    func chooseFilesToImport(for window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Import"
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK { self?.importFiles(panel.urls) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    func importFiles(_ urls: [URL]) {
        guard let placement, work == nil, !urls.isEmpty else { return }
        let mode = project.settings.mediaFiles
        let existing = project.media
        work = mode == .copyIntoProject ? "Copying into the project folder" : "Importing"
        notice = nil
        Task {
            let result = await Task.detached { await MediaImporter.prepare(urls, existing: existing, mode: mode, placement: placement) }.value
            work = nil
            if !result.added.isEmpty {
                store.perform(.addMedia(result.added))
                selection = Set(result.added.map(\.id))
            }
            notice = Self.describe(alreadyThere: result.alreadyThere, failed: result.failed.map { "\($0.name): \($0.reason)" })
        }
    }

    // MARK: Where media files live

    /// Turning copying on copies every file already in the project, then
    /// records both as one undo step. Turning it off changes nothing on disk.
    func setMediaFiles(_ mode: MediaFilesMode) {
        guard mode != project.settings.mediaFiles, work == nil else { return }
        guard mode == .copyIntoProject, let placement else {
            store.perform(.setMediaFiles(mode))
            return
        }
        let media = project.media
        work = "Copying into the project folder"
        notice = nil
        Task {
            let result = await Task.detached { await MediaImporter.collect(media, placement: placement) }.value
            work = nil
            store.perform([.setMediaFiles(.copyIntoProject), .updateMedia(result.updated)])
            notice = Self.describe(alreadyThere: [], failed: result.failed.map { "\($0.name): \($0.reason)" })
        }
    }

    // MARK: The selection

    func removeSelected() {
        guard !selection.isEmpty else { return }
        store.perform(.removeMedia(Array(selection)))
        selection = []
    }

    func showInFinder(_ ids: Set<UUID>) {
        let urls = project.media.filter { ids.contains($0.id) }.compactMap(url(of:))
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    static func describe(alreadyThere: [String], failed: [String]) -> String? {
        var parts: [String] = []
        if alreadyThere.count == 1 { parts.append("\(alreadyThere[0]) is already in the project.") }
        if alreadyThere.count > 1 { parts.append("\(alreadyThere.count) files are already in the project.") }
        if failed.count == 1 { parts.append(failed[0]) }
        if failed.count > 1 { parts.append("\(failed.count) files could not be imported: \(failed.prefix(3).joined(separator: "; "))\(failed.count > 3 ? "; and more" : "").") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}
