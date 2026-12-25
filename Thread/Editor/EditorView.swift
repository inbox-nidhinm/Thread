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
                // The export panel covers the project, not the tabs.
                ZStack {
                VStack(spacing: 0) {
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
                .overlay(alignment: .top) {
                    if (editor.exports.isExporting || editor.exports.finished != nil) && !editor.showExport {
                        ExportStatus(session: editor.exports)
                            .padding(.top, Theme.floatInset)
                            .transition(.opacity)
                    }
                }
                    if editor.showExport {
                        ExportPanel(editor: editor, session: editor.exports)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
            }
            if editor.showSettings {
                ProjectSettingsCard(editor: editor)
                    .transition(.opacity)
            }
            if editor.showShortcuts {
                ShortcutsCard(dismiss: editor.closeShortcuts)
                    .transition(.opacity)
            }
            if let search = editor.search {
                SearchCard(source: search) { [editor] in
                    editor.search = nil
                    MainWindow.window.makeFirstResponder(MainWindow.window.preferredResponder)
                }
                .id(search.id)
                .transition(.opacity)
            }
            MenuLayer()
            DialogLayer()
        }
        .animation(.easeOut(duration: 0.18), value: editor.showLibrary)
        .animation(.easeOut(duration: 0.18), value: editor.showInspector)
        .animation(Theme.exportFade, value: editor.showExport)
        .animation(.easeOut(duration: 0.12), value: editor.showSettings)
        .animation(.easeOut(duration: 0.12), value: editor.showShortcuts)
        .animation(.easeOut(duration: 0.12), value: editor.search != nil)
        .animation(.easeOut(duration: 0.18), value: editor.exports.isExporting || editor.exports.finished != nil)
        .ignoresSafeArea()
        .tint(Theme.fillAccent)
        .environment(\.projectColours, ProjectColours { [weak editor] in editor?.project.colours().compactMap(RGBA.init(hex:)) ?? [] })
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
            .pointerStyle(.image(Image(nsImage: Cursors.resizeVertical.image), hotSpot: .center))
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
