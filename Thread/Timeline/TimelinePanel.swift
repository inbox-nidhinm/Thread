import SwiftUI
import Theme
import ThreadModel

/// The bottom panel, as Twine's timeline (the user, 22 December 2026): one
/// strip with the play controls over the track headers, the ruler, then
/// snapping and the zoom, over the tracks. The ruler is the canvas's own;
/// the controls lie over its two ends.
struct TimelinePanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        TimelineCanvas(editor: editor)
            .overlay(alignment: .topLeading) {
                transport
                    .frame(width: Theme.trackHeader - Theme.hairline, height: Theme.ruler - Theme.hairline)
            }
            .overlay(alignment: .topTrailing) {
                tools
                    .frame(width: Theme.timelineTools, height: Theme.ruler - Theme.hairline)
                    .background(Theme.surfaceSunken)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline)
                    }
            }
    }

    private var transport: some View {
        HStack(spacing: Theme.transportGap) {
            button(.jumpStart, "Go to Start (Home)") {
                editor.isPlaying = false
                editor.setPlayhead(.zero)
            }
            button(.stepBack, "Previous Frame (←)") { editor.step(-1) }
            button(editor.isPlaying ? .pause : .play, editor.isPlaying ? "Pause (Space)" : "Play (Space)", lit: editor.isPlaying) {
                editor.togglePlay()
            }
            button(.stepForward, "Next Frame (→)") { editor.step(1) }
            button(.jumpEnd, "Go to End (End)") {
                editor.isPlaying = false
                editor.setPlayhead(editor.sequenceEnd)
            }
        }
    }

    private var tools: some View {
        HStack(spacing: Theme.transportGap) {
            BarButton(icon: .magnet, help: editor.snapping ? "Snapping is on (N)" : "Snapping is off (N)", isOn: editor.snapping,
                      size: Theme.transportButton, iconBox: Theme.transportIcon, onFill: Theme.fillHighlight) {
                editor.snapping.toggle()
            }
            Rectangle()
                .fill(Theme.borderHairline)
                .frame(width: Theme.hairline, height: Theme.iconRow)
                .padding(.horizontal, Theme.space4)
            button(.zoomOut, "Zoom Out (⌘-)") { editor.timelineView?.zoom(by: 0.5) }
            button(.fitToScreen, "Zoom to Fit (⇧Z)") { editor.timelineView?.zoomToFit() }
            button(.zoomIn, "Zoom In (⌘=)") { editor.timelineView?.zoom(by: 2) }
        }
    }

    private func button(_ icon: Icon, _ help: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        BarButton(icon: icon, help: help, size: Theme.transportButton, iconBox: Theme.transportIcon, lit: lit, action: action)
    }
}
