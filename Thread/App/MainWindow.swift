import AppKit
import SwiftUI

/// The app's one window. It shows the home screen, the New project page or one
/// of the open projects, each a tab in the tab bar along its top (`OpenProjects`).
///
/// The window has one controller for its whole life (`MainWindowController`).
/// Each project keeps an editor of its own (`EditorWindowController`, which
/// AppKit's documents want) that holds no window: its views are put in this
/// one while its tab shows. Closing the window quits, as closing the home
/// window did.
@MainActor
enum MainWindow {
    /// The smallest the window goes, for the home screen and the editor alike
    /// (Twine's): room for the editor's two panels, a viewer and the
    /// timeline.
    static let minimum = NSSize(width: 1200, height: 760)

    static let window: ChromelessWindow = {
        let window = makeChromelessWindow(size: NSSize(width: 1440, height: 920), minSize: minimum)
        // It is kept for the app's whole life.
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("Main")
        return window
    }()

    /// Puts `content` in the window, with a short fade when `fades`, and the
    /// window's buttons back where they belong.
    /// The content never sizes the window: a SwiftUI host would otherwise
    /// set the window's smallest to its own (the editor's let it shrink to
    /// half the width, and kept doing so on the home screen after) or grow
    /// it to fit (the home screen did, with every folder).
    static func present(_ content: NSView, in window: ChromelessWindow, fades: Bool) {
        if let host = content as? any HostingSizing { host.sizesNothing() }
        content.wantsLayer = true
        content.alphaValue = fades ? 0 : 1
        window.contentView = content
        // The window keeps to its `sizeFloor` whatever the content says.
        window.sizeFloor = minimum
        // A window saved smaller than that grows to it, on its screen.
        var frame = window.frame
        if frame.width < minimum.width || frame.height < minimum.height {
            frame.size = NSSize(width: max(frame.width, minimum.width), height: max(frame.height, minimum.height))
            if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                frame.origin.x = min(max(frame.minX, visible.minX), max(visible.maxX - frame.width, visible.minX))
                frame.origin.y = min(max(frame.minY, visible.minY), max(visible.maxY - frame.height, visible.minY))
            }
            window.setFrame(frame, display: false)
        }
        if fades {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                content.animator().alphaValue = 1
            }
        }
        window.clearInitialFocus()
        TrafficLights.retry(in: window)
    }
}

/// The window's one controller. It puts the showing tab's views in the
/// window, and passes the menus' commands, undo and dropped files to that
/// tab: a project's editor (and through it its document) or the home screen.
final class MainWindowController: NSWindowController, NSWindowDelegate {
    static let shared = MainWindowController()

    /// Whether a tab has been put in the window yet.
    private(set) var hasContent = false
    /// The home screen's undo, so nothing typed there joins a project's.
    private let homeUndo = UndoManager()

    private init() {
        let window = MainWindow.window
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = false
        // Files dropped anywhere in a project come in, not only on the
        // canvas: a sound dragged onto the timeline used to slide back.
        window.registerForDraggedTypes([.fileURL])
        window.tabKeys = { OpenProjects.shared.handlesKey($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    func show(_ editor: EditorWindowController) {
        put(editor.content, menus: editor.menus, title: editor.projectName, commands: editor)
    }

    func showHome() {
        let home = HomeWindowController.shared
        put(home.content, menus: home.menus, title: "Thread", commands: home)
        home.didShow()
    }

    func showNewTab() {
        let page = NewTabController.shared
        put(page.content, menus: page.menus, title: "New project", commands: page)
        page.didShow()
    }

    private func put(_ content: NSView, menus: MenuHost, title: String, commands: NSResponder) {
        let window = MainWindow.window
        // The showing tab comes after the window in the responder chain,
        // so the menus' commands (and their ticks and greying) reach it,
        // and only it: a tab set aside is in no chain.
        commands.nextResponder = nil
        window.nextResponder = commands
        // What the last tab's canvas set up for itself goes with it; the
        // next canvas sets its own as it comes into the window.
        window.preferredResponder = nil
        window.isDragOpen = { false }
        window.closeStaleDrag = {}
        window.menus = menus
        window.title = title
        // Only the first content fades in: tabs change at once.
        MainWindow.present(content, in: window, fades: !hasContent)
        hasContent = true
        showWindow(nil)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if let window { TrafficLights.retry(in: window) }
    }

    /// The tab showing: the project's editor, the New project tab or Home.
    private var tab: NSResponder {
        OpenProjects.shared.activeEditor
            ?? (OpenProjects.shared.showsNewTab ? NewTabController.shared : HomeWindowController.shared)
    }

    /// The menus' commands go to the tab showing. It is the window's next
    /// responder (`put`), which is how they reach it; this says the same
    /// to anything that asks the window's controller instead.
    override func supplementalTarget(forAction action: Selector, sender: Any?) -> Any? {
        let tab = tab
        if tab.responds(to: action) { return tab }
        if let target = tab.supplementalTarget(forAction: action, sender: sender) { return target }
        return super.supplementalTarget(forAction: action, sender: sender)
    }

    // MARK: Dropped files

    /// Videos, sounds and pictures dropped anywhere in a project. (The
    /// window hands these to its delegate.)
    @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        OpenProjects.shared.activeEditor?.draggingEntered(sender) ?? []
    }

    @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        OpenProjects.shared.activeEditor?.performDragOperation(sender) ?? false
    }

    // MARK: NSWindowDelegate

    /// Each project has its own undo, and the window's is the showing one's.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        OpenProjects.shared.active?.undoManager ?? homeUndo
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Renames and new files from the Finder show up when you come back.
        if OpenProjects.shared.active == nil { HomeWindowController.shared.library.refresh() }
    }

    /// Closing the window closes every project and, as it is the only
    /// window, the app.
    func windowWillClose(_ notification: Notification) {
        HomeWindowController.shared.windowClosing()
        OpenProjects.shared.windowClosing()
    }
}

/// A SwiftUI host that can be told to leave the window's size alone.
@MainActor
protocol HostingSizing {
    func sizesNothing()
}

extension NSHostingView: HostingSizing {
    func sizesNothing() { sizingOptions = [] }
}
