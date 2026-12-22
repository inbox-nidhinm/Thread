import AppKit
import SwiftUI
import Theme
import ThreadModel

/// The middle: the sequence's picture at the playhead, fitted, on black,
/// with the tool bar floating along its foot as Twine's does.
struct ViewerPanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.surfaceGround.grained()
            PlayerSurface(editor: editor)
                .aspectRatio(CGFloat(editor.sequence.format.width) / CGFloat(max(editor.sequence.format.height, 1)), contentMode: .fit)
                .padding(.horizontal, Theme.floatInset)
                .padding(.top, Theme.floatInset)
                .padding(.bottom, Theme.floatInset * 2 + Theme.barHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            ToolBar(editor: editor)
                .padding(.bottom, Theme.floatInset)
        }
    }
}

/// The viewer's Metal picture (`ViewerNSView`), and the sequence's sound
/// player, made with it.
private struct PlayerSurface: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> ViewerNSView {
        if editor.player == nil { editor.player = SoundPlayer(editor: editor) }
        let view = ViewerNSView(editor: editor)
        editor.viewerView = view
        return view
    }

    func updateNSView(_ view: ViewerNSView, context: Context) {}
}

/// The tools, on a floating bar, as Twine's Design tools: Select and Blade,
/// then Snapping. One highlight slides to the tool in hand.
struct ToolBar: View {
    @Bindable var editor: EditorModel

    var body: some View {
        HStack(spacing: Theme.trayPad) {
            ForEach(Tool.allCases, id: \.self) { tool in
                BarButton(icon: tool.icon, help: "\(tool.title) (\(tool.key))", isOn: editor.tool == tool,
                          size: Theme.modeButton, iconBox: Theme.icon) {
                    editor.tool = tool
                }
            }
            Rectangle()
                .fill(Theme.borderHairline)
                .frame(width: Theme.hairline, height: Theme.iconRow)
            BarButton(icon: .magnet, help: editor.snapping ? "Snapping is on (N)" : "Snapping is off (N)", isOn: editor.snapping,
                      size: Theme.modeButton, iconBox: Theme.icon) {
                editor.snapping.toggle()
            }
        }
        .padding(Theme.menuPad)
        .floatingPanel(corner: Theme.radiusMenu)
        .animation(Theme.hoverGlide, value: editor.tool)
    }
}
