import AppKit
import ThreadAgent
import ThreadEditing
import ThreadExport
import ThreadModel

/// The AI tools' way into the app: its open projects, each through the editor
/// the timeline and the menus use.
@MainActor
final class AppAgentHost: AgentHost {
    var open: [any AgentEditor] { OpenProjects.shared.tabs.map(\.editor) }
    var showing: (any AgentEditor)? { OpenProjects.shared.active?.editor }
    var exportFolder: URL {
        AppSettings.shared.exportFolder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    func projects() -> [AgentProject] {
        let library = HomeWindowController.shared.library
        library.refresh()
        return library.items.map { AgentProject(name: $0.name, url: $0.url, folder: $0.folder?.lastPathComponent) }
    }

    func openProject(at url: URL) async throws -> any AgentEditor {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
        // By path, with links followed (/tmp is /private/tmp).
        func path(_ url: URL?) -> String? { url?.standardizedFileURL.resolvingSymlinksInPath().path }
        guard let project = OpenProjects.shared.tabs.first(where: { path($0.fileURL) == path(url) }) else {
            throw AgentError("Thread opened the project but its tab did not appear")
        }
        return project.editor
    }

    func newProject(named name: String) async throws -> any AgentEditor {
        let editor = try await openProject(at: Creations.makeProject(named: name))
        HomeWindowController.shared.library.refresh()
        return editor
    }
}

extension EditorModel: AgentEditor {
    var url: URL? { document?.fileURL }
    var exporting: Double? { exports.progress }
    var lastExport: Result<URL, AgentError>? { exports.last }

    func ready() async throws {
        // The person's drag is let finish: a change in the middle of it would
        // become part of its undo step, or be written over as it ends.
        let clock = ContinuousClock(), until = clock.now + .seconds(3)
        while store.isLive || (NSApp.isActive && NSEvent.pressedMouseButtons & 1 != 0) {
            guard clock.now < until else { throw AgentError("The person is in the middle of a drag in Thread. Try again in a moment.") }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard versions == nil else { throw AgentError("The person is looking at an earlier version of the project. Nothing can change until they close it.") }
    }

    func undo(redo: Bool) -> String? {
        endTyping()
        let undo = store.undoManager
        guard redo ? undo.canRedo : undo.canUndo else { return nil }
        let name = redo ? undo.redoActionName : undo.undoActionName
        redo ? undo.redo() : undo.undo()
        // Outside a click or a key the document hears of it with the next
        // event, and would not save until one came: this is one.
        if let nudge = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(nudge, atStart: false) }
        return name
    }

    func file(of asset: MediaAsset) -> ExportMedia? {
        url(of: asset).map { ExportMedia(url: $0, kind: asset.kind, name: asset.name) }
    }

    func importFiles(_ urls: [URL], done: @escaping @MainActor (AgentImport) -> Void) throws {
        if let work { throw AgentError("Thread is busy: \(work). Try again when get_status no longer says so.") }
        guard placement != nil else { throw AgentError("The project has no file yet") }
        importFiles(urls, told: { result in
            done(AgentImport(added: result.added.map(\.id), alreadyThere: result.alreadyThere, failed: result.failed.map { "\($0.name): \($0.reason)" }))
        })
    }

    func export(_ settings: ExportSettings, to url: URL) throws {
        guard !isMoving else { throw AgentError("The project is being moved. Try again when that is done.") }
        var media: [UUID: ExportMedia] = [:]
        for asset in store.project.media { media[asset.id] = file(of: asset) }
        exports.run(store.project.sequences[0], media: media, settings: settings, to: url)
    }
}
