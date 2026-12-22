import AppKit
import SwiftUI
import Theme

/// A project's window. Its menu actions (Import Media, Show in Finder) are
/// found through the responder chain.
final class ProjectWindowController: NSWindowController, NSWindowDelegate {
    let model: ProjectModel

    init(document: ProjectDocument) {
        model = ProjectModel(document: document)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Theme.projectWindowStart),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.minSize = Theme.projectWindowMin
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("ProjectWindow")
        if !window.setFrameUsingName("ProjectWindow") { window.center() }
        super.init(window: window)
        window.delegate = self
        window.contentView = NSHostingView(rootView: ProjectView(model: model))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Files moved or put back in the Finder while Thread was in the
    /// background show their right state when it comes back.
    func windowDidBecomeKey(_ notification: Notification) { model.refreshMissing() }

    @objc func importMedia(_ sender: Any?) { model.chooseFilesToImport(for: window) }

    @objc func showProjectInFinder(_ sender: Any?) {
        if let url = (document as? NSDocument)?.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
