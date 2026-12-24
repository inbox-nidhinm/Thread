import AppKit
import SwiftUI
import ThreadModel

/// A project's editor: its tab in the app's one window (`MainWindow`). It
/// holds no window of its own (AppKit's documents want a window controller);
/// its views, kept while the project is open, are put in the window while
/// its tab shows (`OpenProjects`). The window's controller passes the menus'
/// commands here.
final class EditorWindowController: NSWindowController, NSMenuItemValidation {
    let editor: EditorModel
    let menus = MenuHost()
    /// The tab's views, made once and kept while the tab is set aside.
    let content: NSView

    init(document: ProjectDocument) {
        editor = document.editor
        content = NSHostingView(rootView: EditorView(editor: document.editor).environment(menus))
        super.init(window: nil)
        shouldCascadeWindows = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    /// AppKit shows a document's windows when it opens, and again when it is
    /// opened while already open: either way its tab shows.
    override func showWindow(_ sender: Any?) {
        guard let document = document as? ProjectDocument else { return }
        OpenProjects.shared.show(document)
        MainWindow.window.makeFirstResponder(editor.timelineView)
    }

    var projectName: String { (document as? ProjectDocument)?.name ?? "" }

    /// Another tab shows: menus close and playback stops.
    func setAside() {
        editor.fullScreen?.close()
        menus.dismiss()
        editor.search = nil
        editor.finishCommentDraft()
        editor.endTyping()
        editor.closeVersions()
        editor.closeCards()
        editor.isPlaying = false
    }

    /// The project's tab is closing.
    func leave() {
        editor.fullScreen?.close()
        menus.dismiss()
        editor.endTyping()
        editor.isPlaying = false
        editor.player?.close()
        editor.viewerView?.close()
        editor.closeProxies()
        editor.player = nil
        (document as? ProjectDocument)?.removeWindowController(self)
    }

    // MARK: Dropped files

    /// Files dropped anywhere but the timeline come into the library.
    @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFiles(sender).isEmpty ? [] : .copy
    }

    @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFiles(sender)
        guard !urls.isEmpty else { return false }
        editor.importFiles(urls)
        return true
    }

    private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    // MARK: Commands

    @objc func importMedia(_ sender: Any?) { editor.chooseFilesToImport() }
    @objc func saveVersion(_ sender: Any?) { (document as? ProjectDocument)?.keepVersion(asked: true) }
    @objc func showVersions(_ sender: Any?) { editor.versions == nil ? editor.openVersions() : editor.closeVersions() }
    @objc func showProjectSettings(_ sender: Any?) { editor.showSettings ? editor.closeSettings() : editor.openSettings() }
    /// Raises the ⌘K search card, or with it up, puts it away. What it
    /// offers is gathered first, while the timeline has the keyboard, so the
    /// menu commands are judged as the menus would judge them.
    @objc func showSearch(_ sender: Any?) {
        let window = MainWindow.window
        guard editor.search == nil else {
            editor.search = nil
            window.makeFirstResponder(window.preferredResponder)
            return
        }
        guard canSearch else { return }
        menus.dismiss()
        editor.closeCards()
        editor.endTyping()
        // Ends the typing in a field, as a click away from it does.
        window.makeFirstResponder(window.preferredResponder)
        editor.search = editor.searchSource()
    }

    /// Not over the export panel, nor while an earlier version is looked
    /// at, when nothing can be changed.
    private var canSearch: Bool { !editor.showExport && editor.versions == nil }
    /// Help > Keyboard Shortcuts, Twine's card.
    @objc func toggleShortcuts(_ sender: Any?) {
        menus.dismiss()
        editor.search = nil
        editor.showShortcuts ? editor.closeShortcuts() : editor.openShortcuts()
    }
    @objc func closeTab(_ sender: Any?) { OpenProjects.shared.closeActive() }
    @objc func showProjectInFinder(_ sender: Any?) {
        if let url = (document as? ProjectDocument)?.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc func delete(_ sender: Any?) { editor.deleteFocused() }
    @objc override func selectAll(_ sender: Any?) {
        switch editor.focus {
        case .timeline: editor.selection = Set(editor.sequence.allClips.map(\.id))
        case .library: editor.selectedMedia = Set(editor.project.media.map(\.id))
        }
    }
    @objc func deselectAll(_ sender: Any?) {
        editor.selection = []
        editor.selectedMedia = []
        editor.selectedMarker = nil
        editor.selectedTransition = nil
    }

    @objc func splitAtPlayhead(_ sender: Any?) { editor.split(at: editor.playhead) }
    @objc func detachAudio(_ sender: Any?) { editor.detachAudio(editor.selection) }
    @objc func linkClips(_ sender: Any?) { editor.link(editor.selection) }
    @objc func appendToTimeline(_ sender: Any?) { editor.append(editor.project.media.map(\.id).filter(editor.selectedMedia.contains)) }
    @objc func insertAtPlayhead(_ sender: Any?) { editor.placeAtPlayhead(insert: true) }
    @objc func overwriteAtPlayhead(_ sender: Any?) { editor.placeAtPlayhead(insert: false) }
    @objc func duplicateClips(_ sender: Any?) { editor.duplicateSelection() }
    @objc func rippleDelete(_ sender: Any?) { editor.rippleDeleteSelection() }
    @objc func addTransition(_ sender: Any?) { editor.addTransitions() }
    @objc func setSpeedFromMenu(_ sender: NSMenuItem) { editor.setSpeed(editor.selection, Rational(Int64(sender.tag), 100)) }
    @objc func toggleReverse(_ sender: Any?) {
        let reversed = editor.sequence.clips(editor.selection).allSatisfy(\.isReversed)
        editor.setReversed(editor.selection, !reversed)
    }
    @objc func freezeFrame(_ sender: Any?) { editor.freezeFrame() }
    @objc func stitch(_ sender: Any?) { editor.stitch() }
    @objc func openInTwine(_ sender: Any?) { if let id = editor.twineTarget { editor.openInTwine(id) } }

    @objc func pickSelectTool(_ sender: Any?) { editor.tool = .select }
    @objc func pickBladeTool(_ sender: Any?) { editor.tool = .blade }
    @objc func pickTrimTool(_ sender: Any?) { editor.tool = .trim }
    @objc func pickTextTool(_ sender: Any?) { editor.tool = .text }
    @objc func pickCommentTool(_ sender: Any?) { editor.tool = .comment }
    @objc func toggleComments(_ sender: Any?) { editor.toggleComments() }
    @objc func addMarker(_ sender: Any?) { editor.addMarker() }
    @objc func nextMarker(_ sender: Any?) { editor.jumpToMarker(forward: true) }
    @objc func previousMarker(_ sender: Any?) { editor.jumpToMarker(forward: false) }
    @objc func toggleSnapping(_ sender: Any?) { editor.snapping.toggle() }
    @objc func exportMovie(_ sender: Any?) { editor.showExport ? editor.export(in: window) : editor.openExport() }
    @objc func toggleScrubSound(_ sender: Any?) { SoundPlayer.scrubs.toggle() }
    @objc func toggleProxies(_ sender: Any?) { ProxyLibrary.shared.isOn.toggle() }

    @objc func togglePlayback(_ sender: Any?) { editor.togglePlay() }
    @objc func playBackwards(_ sender: Any?) { editor.shuttle(forward: false) }
    @objc func stopPlayback(_ sender: Any?) { editor.stopPlaying() }
    @objc func playForwards(_ sender: Any?) { editor.shuttle(forward: true) }
    @objc func previousFrame(_ sender: Any?) { editor.step(-1) }
    @objc func nextFrame(_ sender: Any?) { editor.step(1) }
    @objc func previousEdit(_ sender: Any?) { editor.jumpToEdit(forward: false) }
    @objc func nextEdit(_ sender: Any?) { editor.jumpToEdit(forward: true) }
    @objc func goToStart(_ sender: Any?) { editor.goToStart() }
    @objc func goToEnd(_ sender: Any?) { editor.goToEnd() }
    @objc func fillScreen(_ sender: Any?) { editor.toggleFullScreen() }

    @objc func toggleLibraryPanel(_ sender: Any?) { editor.showLibrary.toggle() }
    @objc func toggleInspectorPanel(_ sender: Any?) { editor.showInspector.toggle() }
    @objc func zoomIn(_ sender: Any?) { editor.timelineView?.zoom(by: 2) }
    @objc func zoomOut(_ sender: Any?) { editor.timelineView?.zoom(by: 0.5) }
    @objc func zoomToFit(_ sender: Any?) { editor.timelineView?.zoomToFit() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let sequence = editor.sequence
        switch item.action {
        case #selector(importMedia(_:)): return editor.work == nil && editor.versions == nil
        case #selector(showSearch(_:)): return editor.search != nil || canSearch
        case #selector(toggleShortcuts(_:)):
            item.state = editor.showShortcuts ? .on : .off
            return !editor.showExport
        case #selector(saveVersion(_:)): return editor.version == nil
        case #selector(showVersions(_:)):
            item.state = editor.versions == nil ? .off : .on
            return editor.work == nil && !editor.showExport
        case #selector(showProjectSettings(_:)): return editor.versions == nil && !editor.showExport
        case #selector(delete(_:)):
            return editor.focus == .timeline
                ? !editor.selection.isEmpty || editor.selectedMarker != nil || editor.selectedTransition != nil
                : !editor.selectedMedia.isEmpty
        case #selector(splitAtPlayhead(_:)):
            let targets = editor.selection.isEmpty ? sequence.clips(at: editor.playhead) : editor.selection
            return sequence.clips(targets).contains { $0.start < editor.playhead && editor.playhead < $0.end }
        case #selector(detachAudio(_:)): return sequence.hasLinks(editor.selection)
        case #selector(linkClips(_:)):
            return !sequence.clips(editor.selection, .video).isEmpty && !sequence.clips(editor.selection, .audio).isEmpty
                && !sequence.hasLinks(editor.selection)
        case #selector(appendToTimeline(_:)):
            return !editor.selectedMedia.isEmpty
        case #selector(insertAtPlayhead(_:)), #selector(overwriteAtPlayhead(_:)): return !editor.selectedMedia.isEmpty
        case #selector(duplicateClips(_:)): return editor.focus == .timeline && !editor.selection.isEmpty && editor.version == nil
        case #selector(rippleDelete(_:)): return !editor.selection.isEmpty
        case #selector(addTransition(_:)):
            return !sequence.clips(editor.selection, .video).isEmpty
                || (editor.selection.isEmpty && sequence.videoTracks.contains { !$0.clips.isEmpty })
        case #selector(setSpeedFromMenu(_:)):
            let clips = sequence.clips(editor.selection).filter(\.hasSpeed)
            let speeds = Set(clips.map(\.speed))
            item.state = speeds == [Rational(Int64(item.tag), 100)] ? .on : .off
            return !clips.isEmpty
        case #selector(toggleReverse(_:)):
            let clips = sequence.clips(editor.selection).filter(\.hasSpeed)
            item.state = !clips.isEmpty && clips.allSatisfy(\.isReversed) ? .on : .off
            return !clips.isEmpty
        case #selector(freezeFrame(_:)): return editor.freezeTarget != nil
        case #selector(stitch(_:)): return editor.stitchTarget != nil
        case #selector(openInTwine(_:)): return editor.twineTarget != nil
        case #selector(pickSelectTool(_:)): item.state = editor.tool == .select ? .on : .off
        case #selector(pickBladeTool(_:)): item.state = editor.tool == .blade ? .on : .off
        case #selector(pickTrimTool(_:)): item.state = editor.tool == .trim ? .on : .off
        case #selector(pickTextTool(_:)): item.state = editor.tool == .text ? .on : .off
        case #selector(pickCommentTool(_:)): item.state = editor.tool == .comment ? .on : .off
        case #selector(toggleComments(_:)): item.title = (editor.showsComments ? "Hide Comments" : "Show Comments") + "    \u{21E7}C"
        case #selector(nextMarker(_:)): return sequence.markers.contains { $0.time > editor.playhead }
        case #selector(previousMarker(_:)): return sequence.markers.contains { $0.time < editor.playhead }
        case #selector(toggleSnapping(_:)): item.state = editor.snapping ? .on : .off
        case #selector(exportMovie(_:)): return !editor.exports.isExporting && !editor.isMoving && editor.versions == nil && editor.sequenceEnd > .zero
        case #selector(toggleScrubSound(_:)): item.state = SoundPlayer.scrubs ? .on : .off
        case #selector(toggleProxies(_:)): item.state = ProxyLibrary.shared.isOn ? .on : .off
        case #selector(togglePlayback(_:)):
            item.title = (editor.isPlaying ? "Pause" : "Play") + "    Space"
            return !sequence.isEmpty
        case #selector(playBackwards(_:)), #selector(playForwards(_:)): return !sequence.isEmpty
        case #selector(stopPlayback(_:)): return editor.isPlaying
        case #selector(fillScreen(_:)): return editor.canFillScreen
        case #selector(toggleLibraryPanel(_:)): item.title = editor.showLibrary ? "Hide Media Library" : "Show Media Library"
        case #selector(toggleInspectorPanel(_:)): item.title = editor.showInspector ? "Hide Inspector" : "Show Inspector"
        default: break
        }
        return true
    }
}
