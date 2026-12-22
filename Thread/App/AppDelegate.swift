import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A project double-clicked in the Finder arrives around now. Waiting a
        // turn lets it open first, so the welcome window shows only if
        // nothing did.
        DispatchQueue.main.async { WelcomeWindowController.showIfNothingOpen() }
    }

    /// No untitled project at launch: the welcome window is where one starts.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WelcomeWindowController.showIfNothingOpen() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
