import AppKit
import SwiftUI
import Theme

/// The window shown when no project is open: a new project, open one, or one
/// of the recent ones.
final class WelcomeWindowController: NSWindowController {
    static let shared = WelcomeWindowController()

    private init() {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Theme.welcomeSize),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        super.init(window: window)
        window.contentView = NSHostingView(rootView: WelcomeView())
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    static func showIfNothingOpen() {
        if NSDocumentController.shared.documents.isEmpty {
            shared.window?.contentView = NSHostingView(rootView: WelcomeView())
            shared.showWindow(nil)
        } else {
            shared.close()
        }
    }
}

struct WelcomeView: View {
    private let recent = NSDocumentController.shared.recentDocumentURLs

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space16) {
            Text("Thread")
                .font(ThemeFont.display(Theme.welcomeTitle))
                .foregroundStyle(Theme.inkPrimary)
                .padding(.top, Theme.space20)
            HStack(spacing: Theme.space8) {
                Button("New Project") { act { NSDocumentController.shared.newDocument(nil) } }
                    .keyboardShortcut("n")
                    .buttonStyle(.borderedProminent)
                Button("Open…") { act { NSDocumentController.shared.openDocument(nil) } }
                    .keyboardShortcut("o")
            }
            .controlSize(.large)
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(recent, id: \.self) { url in
                        Button {
                            act {
                                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                                    if let error { NSApp.presentError(error) }
                                    WelcomeWindowController.showIfNothingOpen()
                                }
                            }
                        } label: {
                            HStack(spacing: Theme.space8) {
                                IconView(.folder, size: Theme.iconRow).foregroundStyle(Theme.inkSecondary)
                                Text(url.deletingPathExtension().lastPathComponent)
                                    .foregroundStyle(Theme.inkPrimary)
                                Spacer(minLength: 0)
                            }
                            .font(ThemeFont.label)
                            .frame(height: Theme.listRow)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(url.deletingLastPathComponent().path)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.space20)
        .frame(width: Theme.welcomeSize.width, height: Theme.welcomeSize.height, alignment: .topLeading)
        .background(Theme.surfaceGround)
    }

    /// Does the thing, then lets the window go once a project is open.
    private func act(_ action: () -> Void) {
        action()
        DispatchQueue.main.async { WelcomeWindowController.showIfNothingOpen() }
    }
}
