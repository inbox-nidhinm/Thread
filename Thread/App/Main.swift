import AppKit

/// The AppKit app lifecycle rather than SwiftUI's `App`: projects are
/// `NSDocument`s, which SwiftUI's document scenes do not host, and an AppKit
/// main menu validates itself against the responder chain for free. Every
/// window's content is still SwiftUI.
@main
enum ThreadMain {
    static func main() {
        // Started by an AI app, not opened: no windows, only the bridge.
        if CommandLine.arguments.dropFirst().first == AgentCommand.argument { AgentCommand.run() }
        let app = NSApplication.shared
        // The first document controller made becomes the shared one, so it
        // has to exist before anything asks for `NSDocumentController.shared`.
        _ = DocumentController()
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
