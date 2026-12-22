import SwiftUI
import Theme
import ThreadModel

/// The bottom panel: a bar with the playhead's timecode, the transport and
/// the zoom, over the timeline itself.
struct TimelinePanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            bar
            PanelDivider()
            HStack(spacing: 0) {
                TimelineCanvas(editor: editor)
                AudioMeter(editor: editor)
            }
        }
    }

    private var bar: some View {
        ZStack {
            HStack(spacing: Theme.space8) {
                Text(Timecode.string(editor.playhead, rate: editor.rate))
                    .font(Theme.timecode)
                    .foregroundStyle(Theme.inkPrimary)
                    .help("The playhead's place: hours, minutes, seconds and frames")
                Text(Self.format(editor.sequence.format))
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
                Spacer(minLength: 0)
                IconButton(icon: .zoomOut, help: "Zoom Out (⌘-)") { editor.timelineView?.zoom(by: 0.5) }
                IconButton(icon: .fitToScreen, help: "Zoom to Fit (⇧Z)") { editor.timelineView?.zoomToFit() }
                IconButton(icon: .zoomIn, help: "Zoom In (⌘=)") { editor.timelineView?.zoom(by: 2) }
            }
            HStack(spacing: Theme.transportGap) {
                IconButton(icon: .jumpStart, help: "Go to Start (Home)", size: Theme.transportButton, iconBox: Theme.transportIcon) {
                    editor.isPlaying = false
                    editor.setPlayhead(.zero)
                }
                IconButton(icon: .stepBack, help: "Previous Frame (←)", size: Theme.transportButton, iconBox: Theme.transportIcon) {
                    editor.step(-1)
                }
                IconButton(icon: editor.isPlaying ? .pause : .play, help: editor.isPlaying ? "Pause (Space)" : "Play (Space)",
                           size: Theme.transportButton, iconBox: Theme.transportIcon) {
                    editor.togglePlay()
                }
                IconButton(icon: .stepForward, help: "Next Frame (→)", size: Theme.transportButton, iconBox: Theme.transportIcon) {
                    editor.step(1)
                }
                IconButton(icon: .jumpEnd, help: "Go to End (End)", size: Theme.transportButton, iconBox: Theme.transportIcon) {
                    editor.isPlaying = false
                    editor.setPlayhead(editor.sequenceEnd)
                }
            }
        }
        .padding(.horizontal, Theme.panelPad)
        .frame(height: Theme.timelineHead)
    }

    /// "1920 × 1080 · 25 · HDR HLG"
    static func format(_ f: SequenceFormat) -> String {
        "\(f.width) × \(f.height) · \(f.frameRate) fps · \(f.dynamicRange.label)"
    }
}
