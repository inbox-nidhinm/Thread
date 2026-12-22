import SwiftUI
import Theme

/// The project's name over the Home folder it is in, at the top of the
/// media library, as Twine has them over its layers (the user, 22 December
/// 2026). A click on the name renames the project, its folder and file
/// together, as on Home.
struct ProjectTitle: View {
    let editor: EditorModel

    @State private var renaming = false
    @State private var draft = ""
    @State private var hovering = false
    @FocusState private var typing: Bool

    var body: some View {
        // Renames, here or on Home, read the name again.
        let _ = OpenProjects.shared.names
        VStack(alignment: .leading, spacing: Theme.space2) {
            if renaming { field } else {
                HStack(spacing: Theme.space8) {
                    name
                    // Its own view, so only it is drawn again as AI apps
                    // come and go.
                    AgentMark(editor: editor)
                }
            }
            Text(editor.document?.folderName ?? "")
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.panelPad)
        .padding(.vertical, Theme.space14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var name: some View {
        Button {
            draft = editor.document?.name ?? ""
            renaming = true
        } label: {
            Text(editor.document?.name ?? "")
                .font(ThemeFont.title)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
                .padding(.horizontal, Theme.space4)
                .padding(.vertical, Theme.space1)
                .background(RoundedRectangle(cornerRadius: Theme.radiusRow).fill(hovering ? Theme.fillHighlight : .clear))
                .padding(.horizontal, -Theme.space4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Rename")
    }

    private var field: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .font(ThemeFont.title)
            .foregroundStyle(Theme.inkPrimary)
            .padding(.vertical, Theme.space1)
            .focused($typing)
            .onAppear { DispatchQueue.main.async { typing = true } }
            .onSubmit(commit)
            .onExitCommand {
                renaming = false
                UnitField.leaveField()
            }
            .onChange(of: typing) { _, now in if !now, renaming { commit() } }
    }

    private func commit() {
        renaming = false
        hovering = false
        if let document = editor.document {
            HomeWindowController.shared.library.rename(document, to: draft) { editor.notice = $0 }
        }
        UnitField.leaveField()
    }
}
