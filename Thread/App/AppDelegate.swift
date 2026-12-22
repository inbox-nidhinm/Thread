import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Cursors.useAppArrowEverywhere()
        AppSettings.shared.applyAppearance()
        ExportNotice.start()
        NSApp.mainMenu = MainMenu.build()
    }

    /// Settings live on the home screen, so that is where this goes.
    @objc func showSettings(_ sender: Any?) {
        OpenProjects.shared.showHome()
        HomeWindowController.shared.library.showsSettings = true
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
    }

    /// Files may have been moved, or a disk plugged in, while another app was
    /// in front.
    func applicationDidBecomeActive(_ notification: Notification) {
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

    /// The window is the app: closing it quits.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
