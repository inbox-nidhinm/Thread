import AVFoundation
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
            TextSurface(editor: editor)
            CommentsSurface(editor: editor)
            ToolBar(editor: editor)
                .padding(.bottom, Theme.floatInset)
        }
    }

    /// Where the picture is in a viewer of this size: as `body` lays it out,
    /// for the comments, which lie over the whole panel.
    static func picture(of format: SequenceFormat, in size: CGSize) -> CGRect {
        let room = CGRect(x: Theme.floatInset, y: Theme.floatInset, width: max(size.width - Theme.floatInset * 2, 1),
                          height: max(size.height - Theme.floatInset * 3 - Theme.barHeight, 1))
        return AVMakeRect(aspectRatio: CGSize(width: max(format.width, 1), height: max(format.height, 1)), insideRect: room)
    }
}

/// The viewer's Metal picture (`ViewerNSView`), and the sequence's sound
/// player, made with it.
private struct PlayerSurface: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> PlayerHolder {
        if editor.player == nil { editor.player = SoundPlayer(editor: editor) }
        let view = ViewerNSView(editor: editor)
        editor.viewerView = view
        let holder = PlayerHolder()
        holder.hold(view)
        return holder
    }

    func updateNSView(_ view: PlayerHolder, context: Context) {}
}

/// The tools, on a floating bar, as Twine's Design tools. One highlight
/// slides to the tool in hand. Snapping is with the play controls.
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
        }
        .padding(Theme.menuPad)
        .floatingPanel(corner: Theme.radiusMenu)
        .animation(Theme.hoverGlide, value: editor.tool)
    }
}
