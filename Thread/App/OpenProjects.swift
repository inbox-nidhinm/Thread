import AppKit
import Observation

/// The projects open in the window, one tab each, in the tab bar's order,
/// and which tab is showing: a project, Home, or the New project tab. As in
/// Twine, every project keeps its whole editor while it is open; only the
/// showing one is in the window.
///
/// The New project tab (23 December 2026, as Twine's) is what the plus button
/// opens: a page that starts a project or opens a recent one. There is at
/// most one, always after the last project, and it goes when a project opens
/// from it, the project's tab taking its place.
@MainActor
@Observable
final class OpenProjects {
    static let shared = OpenProjects()

    enum Tab {
        case home
        case newProject
        case project(ProjectDocument)
    }

    private(set) var tabs: [ProjectDocument] = []
    /// The project showing, or nil for Home and the New project tab.
    private(set) var active: ProjectDocument?
    /// Whether the New project tab is open, and whether it is showing.
    private(set) var hasNewTab = false
    private(set) var showsNewTab = false
    /// Raised when a tab's name may have changed, so the tab bar reads again.
    private(set) var names = 0

    private init() {}

    var activeEditor: EditorWindowController? { active?.tabController }
    /// Home is showing: not a project, and not the New project tab.
    var showsHome: Bool { active == nil && !showsNewTab }

    func showHome() { show(.home) }

    /// Shows the New project tab, opening it if it is not open.
    func showNewTab() {
        hasNewTab = true
        show(.newProject)
    }

    /// Shows `document`'s tab, adding it after the others if it is new. A
    /// project opened from the New project tab takes that tab's place.
    func show(_ document: ProjectDocument) {
        let opening = !tabs.contains(document)
        if opening {
            tabs.append(document)
            if let url = document.fileURL { HomeWindowController.shared.library.noteOpened(url) }
        }
        let fromNewTab = opening && showsNewTab
        show(.project(document))
        if fromNewTab { dropNewTab() }
    }

    /// Every tab in the bar's order: Home, the projects, the New project tab.
    private var all: [Tab] {
        [.home] + tabs.map { .project($0) } + (hasNewTab ? [.newProject] : [])
    }

    private var showing: Int {
        if showsNewTab { return all.count - 1 }
        guard let active, let index = tabs.firstIndex(of: active) else { return 0 }
        return index + 1
    }

    /// Command-1 is Home, Command-2 to Command-8 the tabs by place and
    /// Command-9 the last.
    func showTab(number: Int) {
        let all = all
        guard number > 1 else { return showHome() }
        guard all.count > 1 else { return }
        if number == 9 { return show(all[all.count - 1]) }
        guard all.indices.contains(number - 1) else { return }
        show(all[number - 1])
    }

    /// Command-1 to Command-9, Control-Tab and Control-Shift-Tab.
    func handlesKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if event.keyCode == 48, flags == [.control] || flags == [.control, .shift] {
            showNeighbour(forward: !flags.contains(.shift))
            return true
        }
        if flags == [.command], let key = event.charactersIgnoringModifiers, let number = Int(key), (1...9).contains(number) {
            showTab(number: number)
            return true
        }
        return false
    }

    func showNeighbour(forward: Bool) {
        let all = all
        show(all[(showing + (forward ? 1 : -1) + all.count) % all.count])
    }

    private func show(_ tab: Tab) {
        let window = MainWindowController.shared
        let same: Bool
        switch tab {
        case .home: same = showsHome
        case .newProject: same = showsNewTab
        case .project(let document): same = active === document
        }
        guard !same || !window.hasContent else {
            window.showWindow(nil)
            return
        }
        if window.hasContent { MainWindow.window.makeFirstResponder(nil) }
        if let old = active?.tabController {
            old.setAside()
        } else if window.hasContent {
            if showsNewTab { NewTabController.shared.setAside() } else { HomeWindowController.shared.setAside() }
        }
        switch tab {
        case .home:
            active = nil
            showsNewTab = false
            window.showHome()
        case .newProject:
            active = nil
            showsNewTab = true
            window.showNewTab()
        case .project(let document):
            guard let editor = document.tabController else { return show(.home) }
            active = document
            showsNewTab = false
            window.show(editor)
        }
        FrameMemory.shared.tabChanged()
    }

    func move(from: Int, to: Int) {
        guard tabs.indices.contains(from), from != to else { return }
        let document = tabs.remove(at: from)
        tabs.insert(document, at: min(max(to, 0), tabs.count))
    }

    func noteRenamed() {
        names += 1
        if let editor = activeEditor { MainWindow.window.title = editor.projectName }
    }

    // MARK: Closing

    /// Closes the showing project's tab (Command-W).
    func closeActive() {
        guard let active else { return }
        close(active)
    }

    /// Closes the New project tab; if it was showing, the tab before it
    /// shows (the last project, or Home).
    func closeNewTab() {
        guard hasNewTab else { return }
        if showsNewTab {
            if let last = tabs.last { show(.project(last)) } else { show(.home) }
        }
        dropNewTab()
    }

    private func dropNewTab() {
        hasNewTab = false
        NewTabController.shared.closed()
    }

    /// Closes `document`'s tab: the tab to its right shows (to its left if it
    /// was the last tab, Home if it was the only one), and the project closes
    /// once it has saved, and then `then` runs.
    func close(_ document: ProjectDocument, then: @escaping () -> Void = {}) {
        guard let index = tabs.firstIndex(of: document) else {
            document.close()
            return then()
        }
        if active === document {
            if index + 1 < tabs.count {
                show(.project(tabs[index + 1]))
            } else if hasNewTab {
                show(.newProject)
            } else if index > 0 {
                show(.project(tabs[index - 1]))
            } else {
                show(.home)
            }
        }
        tabs.remove(at: index)
        document.tabController?.leave()
        FrameMemory.shared.closed()
        document.closeAfterSaving {
            HomeWindowController.shared.library.refresh()
            then()
        }
    }

    /// The window is closing, which quits.
    func windowClosing() {
        for document in tabs { document.tabController?.leave() }
    }
}

extension ProjectDocument {
    /// The editor of this project's tab.
    var tabController: EditorWindowController? {
        windowControllers.lazy.compactMap { $0 as? EditorWindowController }.first
    }
}
