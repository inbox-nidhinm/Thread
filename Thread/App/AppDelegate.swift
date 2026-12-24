import AppKit
import ThreadTwine

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Cursors.useAppCursorsEverywhere()
        AppSettings.shared.applyAppearance()
        ExportNotice.start()
        NSApp.mainMenu = MainMenu.build()
    }

    /// Settings live on the home screen, so that is where this goes.
    @objc func showSettings(_ sender: Any?) {
        OpenProjects.shared.showHome()
        HomeWindowController.shared.library.showsSettings = true
    }

    /// File > New Tab: the New project tab, as the tab bar's plus opens.
    @objc func showNewTab(_ sender: Any?) {
        OpenProjects.shared.showNewTab()
    }

    @objc func showVersionHistory(_ sender: Any?) {
        OpenProjects.shared.showHome()
        HomeWindowController.shared.library.showsVersionHistory = true
    }

    /// The one window opens on Home. A project double-clicked in the Finder
    /// arrives around now and opens in its own tab beside it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        if !MainWindowController.shared.hasContent { OpenProjects.shared.showHome() }
        FrameMemory.shared.start()
        TextFonts.readAhead()
        AgentService.shared.update()
    }

    /// Files may have been moved, or a disk plugged in, while another app was
    /// in front.
    func applicationDidBecomeActive(_ notification: Notification) {
        AgentService.shared.update()
        for project in OpenProjects.shared.tabs {
            project.editor.refreshMissing()
            project.editor.placesChanged()
        }
    }

    /// No untitled project at launch: Home is where one starts.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainWindowController.shared.showWindow(nil) }
        return true
    }

    /// Quitting waits for every project to be saved: a save is written in the
    /// background, so one begun a moment ago may still be going.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for project in OpenProjects.shared.tabs { project.editor.endTyping() }
        // Nothing to wait for is the usual case, and quits at once.
        var left = 1, waits = false, answered = false
        func oneDone() {
            left -= 1
            guard left == 0, waits else { return }
            answer()
        }
        func answer() {
            guard !answered else { return }
            answered = true
            // One that cannot be saved is asked about, as closing it does,
            // while there is still a window to ask on.
            let failed = OpenProjects.shared.tabs.first { $0.saveError != nil && $0.hasUnautosavedChanges }
            if let failed, MainWindow.window.isVisible {
                NSApp.reply(toApplicationShouldTerminate: false)
                OpenProjects.shared.close(failed)
            } else {
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        for case let project as ProjectDocument in NSDocumentController.shared.documents {
            left += 1
            project.whenSaved { oneDone() }
        }
        oneDone()
        guard left > 0 else { return .terminateNow }
        waits = true
        // A save stuck for good (a drive gone mid-write) keeps nobody here.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { answer() }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AgentService.shared.stop()
    }

    /// The window is the app: closing it quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
