import AppKit
import ThreadModel

/// Makes new projects on disk at once, each in a folder of its own in the
/// projects folder (`Creations`), so a project is never unsaved and has a
/// folder for its copied media from the start, then opens it in a tab.
final class DocumentController: NSDocumentController {
    override func newDocument(_ sender: Any?) {
        createAndOpenProject(in: nil)
    }

    /// A new project "Untitled N" in `folder` (a Home folder) or the
    /// projects folder, opened at once, with `footage` brought in.
    func createAndOpenProject(in folder: URL?, footage: [URL] = []) {
        do {
            let url = try Creations.makeProject(in: folder)
            openDocument(withContentsOf: url, display: true) { document, _, error in
                if let error { NSApp.presentError(error) }
                HomeWindowController.shared.library.refresh()
                if !footage.isEmpty, let document = document as? ProjectDocument {
                    DispatchQueue.main.async { document.editor.importFiles(footage) }
                }
            }
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Asks for the footage first, then makes a project holding it, so
    /// cancelling leaves nothing behind.
    func startFromFootage(in folder: URL?) {
        let panel = EditorModel.importPanel()
        panel.beginSheetModal(for: MainWindow.window) { [weak self] response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            self?.createAndOpenProject(in: folder, footage: panel.urls)
        }
    }

    /// A project opened again while its closing save is being written is
    /// opened once that is done, with everything in it.
    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        let closing = documents.lazy.compactMap { $0 as? ProjectDocument }
            .first { $0.isClosing && $0.fileURL?.standardizedFileURL == url.standardizedFileURL }
        guard let closing else {
            return super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
        }
        closing.whenClosed { [self] in
            openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
        }
    }

    /// Projects open in the one window: never in a window of their own.
    override func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(exportedAs: ProjectFormat.typeIdentifier)]
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.beginSheetModal(for: MainWindow.window) { [weak self] response in
            guard response == .OK else { return }
            for url in panel.urls {
                self?.openDocument(withContentsOf: url, display: true) { _, _, error in
                    if let error { NSApp.presentError(error) }
                }
            }
        }
    }
}
