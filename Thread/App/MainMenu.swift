import AppKit

/// The menu bar, built in code. Items name their actions by selector and find
/// their targets through the responder chain, so an item greys out by itself
/// when nothing in front can do it.
enum MainMenu {
    static func build() -> NSMenu {
        let bar = NSMenu()
        bar.addItem(submenu(appMenu()))
        bar.addItem(submenu(fileMenu()))
        bar.addItem(submenu(editMenu()))
        bar.addItem(submenu(clipMenu()))
        bar.addItem(submenu(playbackMenu()))
        bar.addItem(submenu(viewMenu()))
        let window = windowMenu()
        bar.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: "Help")
        help.addItem(item("Keyboard Shortcuts", #selector(EditorWindowController.toggleShortcuts(_:)), "/"))
        bar.addItem(submenu(help))
        NSApp.helpMenu = help
        return bar
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: "Thread")
        menu.addItem(item("About Thread", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        // Named for the app: File > Version History is the project's.
        menu.addItem(item("Thread Version History", #selector(AppDelegate.showVersionHistory(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Settings\u{2026}", #selector(AppDelegate.showSettings(_:)), ","))
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = item("Services", nil)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        menu.addItem(servicesItem)
        menu.addItem(.separator())
        menu.addItem(item("Hide Thread", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit Thread", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(item("New Project", #selector(NSDocumentController.newDocument(_:)), "n"))
        menu.addItem(item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"))
        // Command-T, Twine's key for it, is Add Transition here.
        menu.addItem(item("New Tab", #selector(AppDelegate.showNewTab(_:)), "t", [.command, .option]))
        menu.addItem(item("Search…", #selector(EditorWindowController.showSearch(_:)), "k"))
        let recent = NSMenu(title: "Open Recent")
        recent.addItem(item("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:))))
        let recentItem = item("Open Recent", nil)
        recentItem.submenu = recent
        menu.addItem(recentItem)
        menu.addItem(.separator())
        menu.addItem(item("Import Media…", #selector(EditorWindowController.importMedia(_:)), "i"))
        menu.addItem(item("Export…", #selector(EditorWindowController.exportMovie(_:)), "e"))
        menu.addItem(.separator())
        menu.addItem(item("Save Version", #selector(EditorWindowController.saveVersion(_:)), "s"))
        menu.addItem(item("Version History", #selector(EditorWindowController.showVersions(_:)), "s", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Project Settings\u{2026}", #selector(EditorWindowController.showProjectSettings(_:)), ",", [.command, .option]))
        menu.addItem(.separator())
        menu.addItem(item("Close Tab", #selector(EditorWindowController.closeTab(_:)), "w"))
        menu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]))
        menu.addItem(item("Show Project in Finder", #selector(EditorWindowController.showProjectInFinder(_:)), "r", [.command, .option]))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Duplicate", #selector(EditorWindowController.duplicateClips(_:)), "d"))
        menu.addItem(item("Delete", #selector(NSText.delete(_:))))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(item("Deselect All", #selector(EditorWindowController.deselectAll(_:)), "a", [.command, .shift]))
        return menu
    }

    /// The timeline's edits. Single keys (V, T, B, X, C, N, W, D, E, M) are the timeline's
    /// own, shown in the titles as Twine shows its tool keys.
    private static func clipMenu() -> NSMenu {
        let menu = NSMenu(title: "Clip")
        menu.addItem(item("Select Tool    V", #selector(EditorWindowController.pickSelectTool(_:))))
        menu.addItem(item("Trim Tool    X", #selector(EditorWindowController.pickTrimTool(_:))))
        menu.addItem(item("Blade Tool    B", #selector(EditorWindowController.pickBladeTool(_:))))
        menu.addItem(item("Text Tool    T", #selector(EditorWindowController.pickTextTool(_:))))
        menu.addItem(item("Comment Tool    C", #selector(EditorWindowController.pickCommentTool(_:))))
        menu.addItem(item("Snapping    N", #selector(EditorWindowController.toggleSnapping(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Insert at Playhead    W", #selector(EditorWindowController.insertAtPlayhead(_:))))
        menu.addItem(item("Overwrite at Playhead    D", #selector(EditorWindowController.overwriteAtPlayhead(_:))))
        menu.addItem(item("Append to Timeline    E", #selector(EditorWindowController.appendToTimeline(_:))))
        menu.addItem(item("Split at Playhead", #selector(EditorWindowController.splitAtPlayhead(_:)), "b"))
        menu.addItem(.separator())
        // Shift-Delete is the timeline's own key, so it never reaches past a text field.
        menu.addItem(item("Ripple Delete    \u{21E7}\u{232B}", #selector(EditorWindowController.rippleDelete(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Add Transition", #selector(EditorWindowController.addTransition(_:)), "t"))
        let speed = NSMenu(title: "Speed")
        for (title, percent) in [("Slow 25%", 25), ("Slow 50%", 50), ("Normal", 100), ("Fast 200%", 200), ("Fast 400%", 400)] {
            let entry = item(title, #selector(EditorWindowController.setSpeedFromMenu(_:)))
            entry.tag = percent
            speed.addItem(entry)
        }
        speed.addItem(.separator())
        speed.addItem(item("Reverse Clip", #selector(EditorWindowController.toggleReverse(_:))))
        let speedItem = NSMenuItem(title: "Speed", action: nil, keyEquivalent: "")
        speedItem.submenu = speed
        menu.addItem(speedItem)
        menu.addItem(item("Freeze Frame", #selector(EditorWindowController.freezeFrame(_:)), "f", .option))
        menu.addItem(.separator())
        menu.addItem(item("Stitch in Twine", #selector(EditorWindowController.stitch(_:))))
        menu.addItem(item("Open in Twine", #selector(EditorWindowController.openInTwine(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Detach Audio", #selector(EditorWindowController.detachAudio(_:)), "s", [.control, .shift]))
        menu.addItem(item("Link", #selector(EditorWindowController.linkClips(_:)), "l"))
        menu.addItem(.separator())
        menu.addItem(item("Add Marker    M", #selector(EditorWindowController.addMarker(_:))))
        menu.addItem(item("Next Marker    \u{21E7}M", #selector(EditorWindowController.nextMarker(_:))))
        menu.addItem(item("Previous Marker", #selector(EditorWindowController.previousMarker(_:)), "m", [.command, .shift]))
        return menu
    }

    private static func playbackMenu() -> NSMenu {
        let menu = NSMenu(title: "Playback")
        menu.addItem(item("Play    Space", #selector(EditorWindowController.togglePlayback(_:))))
        menu.addItem(item("Play Backwards    J", #selector(EditorWindowController.playBackwards(_:))))
        menu.addItem(item("Stop    K", #selector(EditorWindowController.stopPlayback(_:))))
        menu.addItem(item("Play Forwards    L", #selector(EditorWindowController.playForwards(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Previous Frame    ←", #selector(EditorWindowController.previousFrame(_:))))
        menu.addItem(item("Next Frame    →", #selector(EditorWindowController.nextFrame(_:))))
        menu.addItem(item("Previous Edit    ↑", #selector(EditorWindowController.previousEdit(_:))))
        menu.addItem(item("Next Edit    ↓", #selector(EditorWindowController.nextEdit(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Go to Start    Home", #selector(EditorWindowController.goToStart(_:))))
        menu.addItem(item("Go to End    End", #selector(EditorWindowController.goToEnd(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Full-Screen Preview    F", #selector(EditorWindowController.fillScreen(_:))))
        menu.addItem(item("Scrub Sound    \u{21E7}S", #selector(EditorWindowController.toggleScrubSound(_:))))
        menu.addItem(item("Use Proxies", #selector(EditorWindowController.toggleProxies(_:))))
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Hide Media Library", #selector(EditorWindowController.toggleLibraryPanel(_:)), "1", [.command, .option]))
        menu.addItem(item("Hide Inspector", #selector(EditorWindowController.toggleInspectorPanel(_:)), "2", [.command, .option]))
        menu.addItem(item("Hide Comments    \u{21E7}C", #selector(EditorWindowController.toggleComments(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Zoom In", #selector(EditorWindowController.zoomIn(_:)), "="))
        menu.addItem(item("Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-"))
        menu.addItem(item("Zoom to Fit    ⇧Z", #selector(EditorWindowController.zoomToFit(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }
}
