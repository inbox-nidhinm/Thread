import SwiftUI
import Theme
import ThreadModel

/// The bottom panel, as Twine's timeline (the user, 22 December 2026): one
/// strip with the play controls and snapping over the track headers, then
/// the ruler, over the tracks. The ruler is the canvas's own; the controls
/// lie over its start. Zoom is by pinch, Option-scroll, keys and the menu.
struct TimelinePanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        TimelineCanvas(editor: editor)
            .overlay(alignment: .topLeading) {
                transport
                    .frame(width: Theme.trackHeader - Theme.hairline, height: Theme.ruler - Theme.hairline)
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
            // Where Twine has Loop.
            BarButton(icon: .magnet, help: editor.snapping ? "Snapping is on (N)" : "Snapping is off (N)", isOn: editor.snapping,
                      size: Theme.transportButton, iconBox: Theme.transportIcon, onFill: Theme.fillHighlight) {
                editor.snapping.toggle()
            }
        }
    }

    private func button(_ icon: Icon, _ help: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        BarButton(icon: icon, help: help, size: Theme.transportButton, iconBox: Theme.transportIcon, lit: lit, action: action)
    }
}
