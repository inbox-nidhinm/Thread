import AppKit
import Theme

extension MainMenu {
    /// The menu bar's commands that can run now, as the ⌘K card lists them
    /// (Twine's way): judged by the menus' own checks at this moment, named
    /// as the menus name them (dropping the keys written into some titles,
    /// which become the shortcut), each run by sending its menu item's
    /// action as a click on it would. The Window menu, the app menu's system
    /// items and Close Window (which quits) are left out, as is anything in
    /// `except`. Clip > Speed's are listed with the clip's others.
    @MainActor
    static func searchSections(except: Set<Selector> = []) -> [SearchSection] {
        guard let bar = NSApp.mainMenu else { return [] }
        let skipped: Set<Selector> = except.union([
            #selector(EditorWindowController.showSearch(_:)), #selector(NSWindow.performClose(_:)),
            #selector(NSApplication.orderFrontStandardAboutPanel(_:)), #selector(NSApplication.hide(_:)),
            #selector(NSApplication.hideOtherApplications(_:)), #selector(NSApplication.unhideAllApplications(_:)),
            #selector(NSApplication.terminate(_:)),
            // What macOS adds to the Edit menu by itself.
            #selector(NSApplication.orderFrontCharacterPalette(_:)), Selector(("startDictation:")),
        ])
        func found(in menu: NSMenu) -> [SearchItem] {
            menu.update()
            return menu.items.flatMap { entry -> [SearchItem] in
                if let more = entry.submenu { return more.title == "Speed" ? found(in: more) : [] }
                guard let action = entry.action, !skipped.contains(action), entry.isEnabled, !entry.isHidden, !entry.isAlternate,
                      !NSStringFromSelector(action).lowercased().contains("autofill") else { return [] }
                let parts = entry.title.components(separatedBy: "    ")
                let title = renamed["\(menu.title)/\(parts[0])"] ?? parts[0]
                let written = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
                return [SearchItem(id: "menu.\(menu.title).\(NSStringFromSelector(action)).\(entry.tag)",
                                   title: title, icon: icons[action] ?? icon(of: menu.title),
                                   shortcut: written ?? shortcut(of: entry), isOn: entry.state == .on,
                                   keywords: (keywords[parts[0]] ?? []) + (menu.title == "Speed" ? ["speed"] : []), run: { [weak entry] in
                    guard let entry else { return }
                    NSApp.sendAction(action, to: entry.target, from: entry)
                })]
            }
        }
        var sections: [SearchSection] = []
        for top in bar.items {
            guard let menu = top.submenu, menu !== NSApp.windowsMenu else { continue }
            let items = found(in: menu)
            if !items.isEmpty { sections.append(SearchSection(title: menu.title, items: items)) }
        }
        // Thread's own, though no menu has it.
        let toggle = SearchItem(id: "app.appearance", title: "Toggle app appearance", icon: .appearance,
                                keywords: ["theme", "dark mode", "light mode"], run: { AppSettings.shared.toggleAppearance() })
        if let i = sections.firstIndex(where: { $0.title == "Thread" }) {
            sections[i] = SearchSection(title: "Thread", items: sections[i].items + [toggle])
        } else {
            sections.append(SearchSection(title: "Thread", items: [toggle]))
        }
        // The menus in the order the card lists them: editing first.
        let order = ["Clip", "Edit", "Playback", "View", "File", "Help", "Thread"]
        return sections.sorted { (order.firstIndex(of: $0.title) ?? order.count) < (order.firstIndex(of: $1.title) ?? order.count) }
    }

    /// The icon a menu command shows when it has none of its own in `icons`.
    private static func icon(of menu: String) -> Icon {
        switch menu {
        case "File": .folder
        case "Edit": .edit
        case "Clip": .video
        case "Speed": .stopwatch
        case "Playback": .play
        case "View": .eye
        case "Help": .help
        default: .settings
        }
    }

    /// By the command's action, so a title that changes (Hide Inspector,
    /// Show Inspector) keeps its icon.
    @MainActor
    private static let icons: [Selector: Icon] = [
        // Thread
        #selector(AppDelegate.showVersionHistory(_:)): .history,
        #selector(AppDelegate.showSettings(_:)): .settings,
        // File
        #selector(NSDocumentController.newDocument(_:)): .fileAdd,
        #selector(NSDocumentController.openDocument(_:)): .folderOpen,
        #selector(AppDelegate.showNewTab(_:)): .plus,
        #selector(EditorWindowController.importMedia(_:)): .fileImport,
        #selector(EditorWindowController.exportMovie(_:)): .export,
        #selector(EditorWindowController.saveVersion(_:)): .save,
        #selector(EditorWindowController.showVersions(_:)): .history,
        #selector(EditorWindowController.showProjectSettings(_:)): .settings,
        #selector(EditorWindowController.closeTab(_:)): .close,
        #selector(EditorWindowController.showProjectInFinder(_:)): .folderOpen,
        // Edit
        NSSelectorFromString("undo:"): .undo,
        NSSelectorFromString("redo:"): .redo,
        #selector(NSText.cut(_:)): .cut,
        #selector(NSText.copy(_:)): .copy,
        #selector(NSText.paste(_:)): .paste,
        #selector(EditorWindowController.duplicateClips(_:)): .copy,
        #selector(NSText.delete(_:)): .trash,
        #selector(NSText.selectAll(_:)): .select,
        #selector(EditorWindowController.deselectAll(_:)): .close,
        // Clip
        #selector(EditorWindowController.toggleSnapping(_:)): .magnet,
        #selector(EditorWindowController.insertAtPlayhead(_:)): .spanStart,
        #selector(EditorWindowController.overwriteAtPlayhead(_:)): .paste,
        #selector(EditorWindowController.appendToTimeline(_:)): .spanEnd,
        #selector(EditorWindowController.splitAtPlayhead(_:)): .blade,
        #selector(EditorWindowController.rippleDelete(_:)): .trash,
        #selector(EditorWindowController.addTransition(_:)): .opacity,
        #selector(EditorWindowController.toggleReverse(_:)): .reverse,
        #selector(EditorWindowController.freezeFrame(_:)): .freeze,
        #selector(EditorWindowController.stitch(_:)): .easing,
        #selector(EditorWindowController.openInTwine(_:)): .easing,
        #selector(EditorWindowController.detachAudio(_:)): .unlink,
        #selector(EditorWindowController.linkClips(_:)): .link,
        #selector(EditorWindowController.addMarker(_:)): .keyframe,
        #selector(EditorWindowController.nextMarker(_:)): .keyframeNext,
        #selector(EditorWindowController.previousMarker(_:)): .keyframePrev,
        // Playback
        #selector(EditorWindowController.togglePlayback(_:)): .play,
        #selector(EditorWindowController.playBackwards(_:)): .play,
        #selector(EditorWindowController.stopPlayback(_:)): .pause,
        #selector(EditorWindowController.playForwards(_:)): .play,
        #selector(EditorWindowController.previousFrame(_:)): .stepBack,
        #selector(EditorWindowController.nextFrame(_:)): .stepForward,
        #selector(EditorWindowController.previousEdit(_:)): .arrowUp,
        #selector(EditorWindowController.nextEdit(_:)): .arrowDown,
        #selector(EditorWindowController.goToStart(_:)): .jumpStart,
        #selector(EditorWindowController.goToEnd(_:)): .jumpEnd,
        #selector(EditorWindowController.fillScreen(_:)): .fullScreen,
        #selector(EditorWindowController.toggleScrubSound(_:)): .speaker,
        #selector(EditorWindowController.toggleProxies(_:)): .video,
        // View
        #selector(EditorWindowController.toggleLibraryPanel(_:)): .sidebarLeft,
        #selector(EditorWindowController.toggleInspectorPanel(_:)): .sidebarRight,
        #selector(EditorWindowController.zoomIn(_:)): .zoomIn,
        #selector(EditorWindowController.zoomOut(_:)): .zoomOut,
        #selector(EditorWindowController.zoomToFit(_:)): .fitToScreen,
        #selector(NSWindow.toggleFullScreen(_:)): .fullScreen,
        // Help
        #selector(EditorWindowController.toggleShortcuts(_:)): .keyboard,
    ]

    /// Menu items whose name only reads plainly in their menu.
    private static let renamed: [String: String] = [
        "Speed/Slow 25%": "Speed 25%",
        "Speed/Slow 50%": "Speed 50%",
        "Speed/Normal": "Speed 100%",
        "Speed/Fast 200%": "Speed 200%",
        "Speed/Fast 400%": "Speed 400%",
        "File/Version History": "Project Version History",
    ]

    /// Other words people search by.
    private static let keywords: [String: [String]] = [
        "Export…": ["render", "movie", "video", "save as"],
        "Import Media…": ["footage", "picture", "image", "video", "sound", "audio"],
        "Project Settings…": ["resolution", "frame rate", "size", "colour", "proxy", "soft fade"],
        "Settings…": ["preferences", "options", "theme"],
        "Split at Playhead": ["cut", "blade", "razor"],
        "Add Transition": ["dissolve", "fade", "wipe", "dip"],
        "Add Marker": ["note"],
        "Duplicate": ["copy", "repeat"],
        "Snapping": ["snap", "magnet"],
        "Insert at Playhead": ["add"],
        "Append to Timeline": ["add"],
        "Freeze Frame": ["hold", "still"],
        "Stitch in Twine": ["stitching", "add graphics", "title", "animation", "motion", "overlay"],
        "Open in Twine": ["stitch", "edit graphics", "animation"],
        "Slow 25%": ["slow motion", "slower"],
        "Slow 50%": ["slow motion", "slower"],
        "Normal": ["normal speed"],
        "Fast 200%": ["fast", "faster"],
        "Fast 400%": ["fast", "faster"],
        "Reverse Clip": ["backwards"],
        "Detach Audio": ["unlink", "sound"],
        "Play": ["play", "pause"],
        "Pause": ["play", "pause"],
        "Full-Screen Preview": ["fullscreen", "watch", "present", "theatre"],
        "Hide Media Library": ["library panel", "sidebar"],
        "Show Media Library": ["library panel", "sidebar"],
        "Hide Inspector": ["inspector panel", "sidebar"],
        "Show Inspector": ["inspector panel", "sidebar"],
        "Zoom to Fit": ["fit"],
        "Save Version": ["snapshot"],
        "Keyboard Shortcuts": ["keys", "help"],
    ]

    /// A menu item's key, as the menu draws it: ⇧⌘Z.
    private static func shortcut(of entry: NSMenuItem) -> String? {
        guard !entry.keyEquivalent.isEmpty else { return nil }
        let m = entry.keyEquivalentModifierMask
        // macOS gives Enter Full Screen the globe key.
        var out = m.contains(.function) ? "fn " : ""
        if m.contains(.control) { out += "⌃" }
        if m.contains(.option) { out += "⌥" }
        if m.contains(.shift) || entry.keyEquivalent != entry.keyEquivalent.lowercased() { out += "⇧" }
        if m.contains(.command) { out += "⌘" }
        return out + entry.keyEquivalent.uppercased()
    }
}
