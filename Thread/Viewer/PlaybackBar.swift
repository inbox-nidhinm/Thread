import AppKit
import SwiftUI
import Theme
import ThreadModel

/// The full-screen preview's controls (Thread / Playback bar): to the start,
/// a frame back, play, a frame on, to the end, the time, the seek bar, the
/// length, and out again at the far end.
struct PlaybackBar: View {
    let preview: FullScreenPreview

    /// Where along the seek bar the pointer is, and where the seek bar is in
    /// the bar, for the time tag over it.
    @State private var pointed: CGFloat?
    @State private var seekFrame = CGRect.zero

    private var editor: EditorModel { preview.editor }

    /// Where the bar is on a screen of `size`, measured up from its foot.
    static func frame(in size: CGSize) -> CGRect {
        let width = min(Theme.playbackBar, max(size.width - Theme.playbackBarInset * 2, 0))
        return CGRect(x: ((size.width - width) / 2).rounded(), y: Theme.playbackBarInset, width: width, height: Theme.playbackBarHeight)
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = Self.frame(in: proxy.size)
            bar
                .frame(width: frame.width, height: frame.height)
                .floatingPanel(corner: Theme.radiusDialog)
                .overlay(alignment: .topLeading) { tag }
                .coordinateSpace(.named(Self.space))
                .position(x: frame.midX, y: proxy.size.height - frame.midY)
        }
        .opacity(preview.showsBar ? 1 : 0)
        .animation(preview.showsBar ? Theme.playbackBarIn : Theme.playbackBarOut, value: preview.showsBar)
        .ignoresSafeArea()
        .onChange(of: editor.isPlaying) { preview.playingChanged() }
    }

    nonisolated private static let space = "bar"

    private var bar: some View {
        HStack(spacing: Theme.space12) {
            HStack(spacing: Theme.space2) {
                button(.jumpStart, "Go to Start (Home)") { editor.goToStart() }
                button(.stepBack, "Previous Frame (←)") { editor.step(-1) }
                button(editor.isPlaying ? .pause : .play, editor.isPlaying ? "Pause (Space)" : "Play (Space)", lit: true) { editor.togglePlay() }
                button(.stepForward, "Next Frame (→)") { editor.step(1) }
                button(.jumpEnd, "Go to End (End)") { editor.goToEnd() }
            }
            time(editor.playhead)
                .foregroundStyle(Theme.inkPrimary)
            SeekBar(preview: preview, pointed: $pointed)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { seekFrame = $0 }
            time(editor.sequenceEnd)
                .foregroundStyle(Theme.inkSecondary)
            button(.exitFullScreen, "Exit Full Screen (F)") { preview.close() }
        }
        .padding(Theme.space8)
    }

    private func button(_ icon: Icon, _ help: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        BarButton(icon: icon, help: help, size: Theme.button, iconBox: Theme.icon, lit: lit) {
            action()
            preview.stir()
        }
    }

    private func time(_ time: Rational) -> some View {
        Text(Timecode.string(time, rate: editor.rate))
            .font(ThemeFont.labelMedium)
            .monospacedDigit()
            .fixedSize()
    }

    /// The time under the pointer, or at the knob while it is held.
    @ViewBuilder private var tag: some View {
        if let at = preview.isSeeking ? SeekBar.share(of: editor) * seekFrame.width : pointed {
            let shown = preview.isSeeking ? editor.playhead
                : preview.time(at: at / max(seekFrame.width, 1)).floored(to: editor.rate)
            time(shown)
                .foregroundStyle(Theme.inkPrimary)
                .padding(.horizontal, Theme.space8)
                .frame(height: Theme.seekTag)
                .floatingPanel(corner: Theme.radiusControl)
                .fixedSize()
                // Its middle over the place it tells the time of.
                .frame(width: 0)
                .offset(x: seekFrame.minX + at, y: seekFrame.minY - Theme.seekTagLift)
                .allowsHitTesting(false)
        }
    }
}

/// Thread / Seek bar: how far the video has got, dragged to go elsewhere.
/// White, not the accent, as it lies over footage.
private struct SeekBar: View {
    let preview: FullScreenPreview
    @Binding var pointed: CGFloat?
    @FocusState private var focused: Bool

    static func share(of editor: EditorModel) -> Double {
        let length = editor.sequenceEnd.seconds
        return length > 0 ? min(max(editor.playhead.seconds / length, 0), 1) : 0
    }

    private var isLifted: Bool { pointed != nil || preview.isSeeking }

    var body: some View {
        let share = Self.share(of: preview.editor)
        let track = isLifted ? Theme.seekTrackHover : Theme.seekTrack
        let knob = isLifted ? Theme.seekKnobHover : Theme.seekKnob
        GeometryReader { proxy in
            let played = proxy.size.width * share
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fillHighlightStrong)
                    .frame(height: track)
                Capsule().fill(Theme.inkPrimary)
                    .frame(width: played, height: track)
                if let pointed, !preview.isSeeking {
                    RoundedRectangle(cornerRadius: Theme.seekMark / 2).fill(Theme.inkPrimary)
                        .frame(width: Theme.seekMark, height: Theme.seekMarkHeight)
                        .offset(x: pointed - Theme.seekMark / 2)
                }
                Circle().fill(Theme.fillKnob)
                    .shadow(color: Theme.knobShadow, radius: 1, y: 1)
                    .overlay {
                        if focused {
                            Circle().inset(by: -Theme.seekFocusGap).strokeBorder(Theme.borderFocus, lineWidth: Theme.seekFocusLine)
                        }
                    }
                    .frame(width: knob, height: knob)
                    .offset(x: played - knob / 2)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: Theme.seekBar)
        .animation(Theme.playbackBarIn, value: isLifted)
        .overlay(SeekSurface(preview: preview, pointed: $pointed))
        .focusable(interactions: .activate)
        .focused($focused)
        .focusEffectDisabled()
        .accessibilityElement()
        .accessibilityLabel("Seek")
        .accessibilityValue(Timecode.string(preview.editor.playhead, rate: preview.editor.rate))
        .accessibilityAdjustableAction { preview.editor.step($0 == .increment ? 1 : -1) }
    }
}

/// Takes the seek bar's presses and drags, wherever the pointer goes once
/// it is pressed.
private struct SeekSurface: NSViewRepresentable {
    let preview: FullScreenPreview
    @Binding var pointed: CGFloat?

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.preview = preview
        view.point = { if pointed != $0 { pointed = $0 } }
    }

    final class Surface: NSView {
        weak var preview: FullScreenPreview?
        var point: (CGFloat?) -> Void = { _ in }

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not built from a nib") }

        private func place(_ event: NSEvent) -> CGFloat {
            min(max(convert(event.locationInWindow, from: nil).x, 0), bounds.width)
        }

        override func mouseEntered(with event: NSEvent) { point(place(event)) }
        override func mouseMoved(with event: NSEvent) {
            point(place(event))
            super.mouseMoved(with: event)
        }
        override func mouseExited(with event: NSEvent) { point(nil) }

        override func mouseDown(with event: NSEvent) { seek(event) }
        override func mouseDragged(with event: NSEvent) { seek(event) }
        override func mouseUp(with event: NSEvent) {
            preview?.endSeek()
            let inside = bounds.contains(convert(event.locationInWindow, from: nil))
            point(inside ? place(event) : nil)
        }

        private func seek(_ event: NSEvent) {
            preview?.seek(to: place(event) / max(bounds.width, 1))
        }
    }
}
