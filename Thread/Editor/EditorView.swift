import SwiftUI
import Theme

/// A project's tab: the tab bar, then the media library, the viewer and the
/// inspector side by side, and the timeline across the foot. One flush
/// surface, as Twine's editor: panels meet edge to edge, parted by
/// hairlines, and hiding one hands its room to the viewer.
struct EditorView: View {
    @Bindable var editor: EditorModel

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                TabBar()
                HStack(spacing: 0) {
                    if editor.showLibrary {
                        MediaLibraryPanel(editor: editor)
                            .frame(width: Theme.libraryWidth)
                            .frame(maxHeight: .infinity)
                            .flushPanel(edge: .trailing)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    ViewerPanel(editor: editor)
                    if editor.showInspector {
                        InspectorPanel(editor: editor)
                            .frame(width: Theme.panelWidth)
                            .frame(maxHeight: .infinity)
                            .flushPanel(edge: .leading)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                TimelinePanel(editor: editor)
                    .frame(height: editor.timelineHeight)
                    .frame(maxWidth: .infinity)
                    .flushPanel(edge: .top)
                    .overlay(alignment: .top) { TimelineGrip(editor: editor) }
            }
            MenuLayer()
            DialogLayer()
        }
        .animation(.easeOut(duration: 0.18), value: editor.showLibrary)
        .animation(.easeOut(duration: 0.18), value: editor.showInspector)
        .ignoresSafeArea()
        .tint(Theme.fillAccent)
    }
}

/// The timeline's top edge, dragged to give it more or less of the window.
private struct TimelineGrip: View {
    @Bindable var editor: EditorModel
    @State private var start: CGFloat?

    var body: some View {
        Color.clear
            .frame(height: Theme.resizeEdge)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: .top))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let from = start ?? editor.timelineHeight
                    start = from
                    let range = EditorModel.timelineHeightRange
                    editor.timelineHeight = min(max(from - value.translation.height, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in
                    start = nil
                    editor.saveTimelineHeight()
                })
    }
}
