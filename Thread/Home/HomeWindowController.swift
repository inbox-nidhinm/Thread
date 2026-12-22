import AppKit
import SwiftUI

/// The home screen: the first tab of the app's one window, shown at launch
/// and whenever Home is chosen. Like a project's editor it holds no window of
/// its own; the window's controller passes the menus' commands here while it
/// shows.
final class HomeWindowController: NSWindowController {
    static let shared = HomeWindowController()

    let library = Library()
    let menus = MenuHost()
    /// The home screen's views, made once and kept.
    var content: NSView {
        if let made { return made }
        let view = NSHostingView(rootView: HomeView(library: library).environment(menus))
        made = view
        return view
    }
    private var made: NSView?

    private init() {
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    override func showWindow(_ sender: Any?) {
        OpenProjects.shared.showHome()
    }

    func didShow() {
        library.refresh()
    }

    /// Raises the ⌘K search card, or with it up, puts it away.
    @objc func showSearch(_ sender: Any?) {
        guard library.search == nil else {
            library.search = nil
            MainWindow.window.makeFirstResponder(nil)
            return
        }
        menus.dismiss()
        library.showsVersionHistory = false
        library.search = library.searchSource()
    }

    func setAside() {
        menus.dismiss()
        library.showsVersionHistory = false
        library.search = nil
    }

    func windowClosing() {
        menus.dismiss()
        library.search = nil
    }
}
