import SwiftUI
import AppKit
import Observation
import Theme

/// A question the window asks, in Twine's own card rather than a system
/// alert (the re-DS page's dialogs, 11 December 2026): a title, a line
/// saying what follows, and pill buttons at the bottom right, over the whole
/// window with the window dimmed behind it. The answer comes back later, as
/// a sheet's did, so callers are unchanged. Every screen (Home, the editor,
/// the new tab page) draws the one asked for in its `DialogLayer`, over its
/// menus, so it shows whichever tab is in front.
@MainActor @Observable
final class Dialog {
    struct Choice {
        let title: String
        var kind: PillKind = .outline
        /// Return picks it.
        var isDefault = false
        /// Escape picks it.
        var isCancel = false
        let action: () -> Void
    }

    struct Question: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let choices: [Choice]
        /// A form's rows, drawn between the title and the buttons, with a
        /// close cross at the top right (Thread DS's Form dialog).
        var content: AnyView? = nil
        var width: CGFloat = Theme.dialogWidth
    }

    static let shared = Dialog()

    /// The one up, if any: a second question waits for the first.
    private(set) var current: Question?
    @ObservationIgnored private var waiting: [Question] = []
    /// What had the keyboard before, given it back after.
    @ObservationIgnored private weak var previous: NSResponder?

    static func ask(_ title: String, _ message: String, _ choices: [Choice]) {
        shared.ask(Question(title: title, message: message, choices: choices))
    }

    /// A dialog holding a form: `content` between the title and the buttons.
    static func form(_ title: String, width: CGFloat, _ choices: [Choice], @ViewBuilder content: () -> some View) {
        shared.ask(Question(title: title, message: "", choices: choices, content: AnyView(content()), width: width))
    }

    private func ask(_ question: Question) {
        guard current == nil else { return waiting.append(question) }
        // Nothing behind the dialog takes keys while it is up: Delete or
        // Space never reach the canvas. Return and Escape still reach its
        // buttons, as key equivalents.
        let window = MainWindow.window
        previous = window.firstResponder
        window.makeFirstResponder(nil)
        current = question
    }

    fileprivate func pick(_ choice: Choice) {
        current = nil
        if let previous { MainWindow.window.makeFirstResponder(previous) }
        choice.action()
        if current == nil, !waiting.isEmpty { ask(waiting.removeFirst()) }
    }
}

/// Where a screen draws the dialog asked for. Put it over everything else.
struct DialogLayer: View {
    private var dialog = Dialog.shared

    var body: some View {
        ZStack {
            if let question = dialog.current {
                DialogCard(question: question, pick: dialog.pick)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: dialog.current?.id)
    }
}

/// The re-DS dialog: 384 wide, 16 round, 16 of padding, on the ground with
/// a half-point line; the title over what follows, 6 apart, then the buttons
/// at the bottom right, 8 apart.
private struct DialogCard: View {
    let question: Dialog.Question
    let pick: (Dialog.Choice) -> Void

    var body: some View {
        ZStack {
            Theme.dialogScrim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                // Clicks never reach what is behind.
                .onTapGesture {}
            VStack(alignment: .leading, spacing: Theme.dialogPad) {
                VStack(alignment: .leading, spacing: Theme.space6) {
                    HStack(alignment: .top, spacing: Theme.space8) {
                        Text(question.title)
                            .font(ThemeFont.title)
                            .foregroundStyle(Theme.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if question.content != nil, let cancel = question.choices.first(where: \.isCancel) {
                            Spacer(minLength: 0)
                            IconButton(icon: .close, help: "Close (Esc)") { pick(cancel) }
                        }
                    }
                    if !question.message.isEmpty {
                        Text(question.message)
                            .font(ThemeFont.label)
                            .foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let content = question.content { content }
                HStack(spacing: Theme.space8) {
                    Spacer(minLength: 0)
                    ForEach(question.choices.indices, id: \.self) { i in
                        button(question.choices[i])
                    }
                }
            }
            .padding(question.content == nil ? Theme.dialogPad : Theme.dialogFormPad)
            .frame(width: question.width)
            .floatingPanel(corner: Theme.radiusDialog, fill: Theme.surfaceGround)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder private func button(_ choice: Dialog.Choice) -> some View {
        let pill = PillButton(title: choice.title, kind: choice.kind) { pick(choice) }
        if choice.isDefault {
            pill.keyboardShortcut(.defaultAction)
        } else if choice.isCancel {
            pill.keyboardShortcut(.cancelAction)
        } else {
            pill
        }
    }
}
