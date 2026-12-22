import AppKit
import SwiftUI
import Theme
import ThreadExport
import ThreadModel

/// Export, as Twine's panel over the whole project: the settings down the
/// left, and on the right a preview of exactly what will be written, which
/// plays the range with its sound. Exporting sends the player up and out and
/// brings a counter up from below, rolling from number to number as the
/// frames are written; when it ends they trade places back, and the button
/// offers to export again. The cross or Escape puts the panel away; an
/// export still running carries on, shown by the card over the viewer.
struct ExportPanel: View {
    @Bindable var editor: EditorModel
    @Bindable var session: ExportSession

    /// The counter's number, kept after an export ends so it leaves showing
    /// where it got to.
    @State private var percent = 0
    /// Follows the export, but lets go a moment after it ends, so the last
    /// rolls finish before the counter leaves.
    @State private var showsCounter = false

    private var format: SequenceFormat { editor.sequence.format }
    private var end: Rational { editor.sequenceEnd }
    /// What the export holds.
    private var span: Range<Rational> { ExportSession.fitted(session.range, to: end) ?? .zero..<end }

    var body: some View {
        HStack(spacing: 0) {
            settingsColumn
                .frame(width: Theme.exportColumn)
            Rectangle()
                .fill(Theme.borderHairline)
                .frame(width: Theme.hairline)
            stage
        }
        .overlay(alignment: .topTrailing) {
            IconButton(icon: .close, help: "Close (Esc)") { editor.closeExport() }
                .keyboardShortcut(.cancelAction)
                .padding(Theme.buttonInset)
        }
        .floatingPanel(corner: Theme.radiusDialog)
        .padding(Theme.floatInset)
        .background(Theme.surfaceGround.grained().ignoresSafeArea())
        // Clicks never reach the project underneath.
        .contentShape(Rectangle())
        .onAppear {
            if session.isExporting {
                percent = Int(((session.progress ?? 0) * 100).rounded(.down))
                showsCounter = true
            }
            if !span.contains(editor.playhead) { editor.setPlayhead(span.lowerBound) }
        }
        .onChange(of: session.progress) { _, progress in
            if let progress { percent = Int((progress * 100).rounded(.down)) }
        }
        .onChange(of: session.isExporting) { _, exporting in
            if exporting {
                percent = 0
                showsCounter = true
            } else {
                percent = Int((session.lastProgress * 100).rounded(.down))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
                    if !session.isExporting { showsCounter = false }
                }
            }
        }
        // The preview stops at the range's end, and a new range moves the
        // playhead into it.
        .onChange(of: editor.playhead) { _, time in
            if editor.isPlaying, time >= span.upperBound {
                editor.isPlaying = false
                editor.setPlayhead(max(span.upperBound - format.frameRate.frameDuration, span.lowerBound))
            }
        }
        .onChange(of: session.range) { _, _ in
            if !span.contains(editor.playhead) { editor.setPlayhead(span.lowerBound) }
        }
        // A range set for a longer sequence never outlives it.
        .onChange(of: end, initial: true) { _, end in
            let fitted = ExportSession.fitted(session.range, to: end)
            if fitted != session.range { session.range = fitted }
        }
    }

    // MARK: Settings

    private var settingsColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editor.name.isEmpty ? editor.sequence.name : editor.name)
                .font(ThemeFont.display(Theme.exportTitle))
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(2)
                .padding(Theme.panelPad)
            Group {
                PanelDivider()
                formatSection
                PanelDivider()
                rangeSection
                if editor.hasSound {
                    PanelDivider()
                    ToggleRow(label: "Audio", isOn: session.sound) { session.sound.toggle() }
                        .padding(Theme.panelPad)
                }
            }
            .disabled(session.isExporting)
            .opacity(session.isExporting ? 0.5 : 1)
            PanelDivider()
            Spacer(minLength: Theme.panelPad)
            PanelDivider()
            actions
        }
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            Text("Export format")
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
            MenuField(value: sizeTitle, entries: sizeEntries)
                .help("Size")
            HStack(spacing: Theme.space8) {
                MenuField(value: session.kind.title, entries: formatEntries)
                    .help(formatHelp)
                MenuField(value: "\(format.frameRate) fps", entries: { [] }, isEnabled: false)
                    .help("Frame rate: the sequence's own")
            }
        }
        .padding(Theme.panelPad)
    }

    private var rangeSection: some View {
        VStack(alignment: .leading, spacing: Theme.space8) {
            MenuRow(label: "Range", value: session.range == nil ? "Whole sequence" : "Part of the sequence", entries: rangeEntries)
            if let range = session.range {
                HStack(spacing: Theme.space8) {
                    UnitField(icon: .spanStart, value: range.lowerBound.seconds, decimals: 2, suffix: "s",
                              accepts: { $0 >= 0 && $0 < range.upperBound.seconds }) { v in
                        // Snapping to a frame can round up to the end.
                        let from = snapped(v)
                        if from < range.upperBound { session.range = from..<range.upperBound }
                    }
                    .help("From")
                    UnitField(icon: .spanEnd, value: range.upperBound.seconds, decimals: 2, suffix: "s",
                              accepts: { $0 > range.lowerBound.seconds }) { v in
                        let to = min(snapped(v), end)
                        if to > range.lowerBound { session.range = range.lowerBound..<to }
                    }
                    .help("To")
                }
            }
        }
        .padding(Theme.panelPad)
    }

    private var actions: some View {
        VStack(spacing: Theme.space8) {
            PrimaryButton(title: session.isExporting ? "Cancel" : session.completed != nil ? "Export again" : "Export",
                          quiet: session.isExporting) {
                if session.isExporting {
                    session.cancel()
                } else {
                    editor.export(in: MainWindow.window)
                }
            }
            .help(session.isExporting ? "Cancel export" : "Export (⌘E)")
            if let url = session.completed, !session.isExporting {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Text("Show \(url.lastPathComponent) in Finder")
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity)
                        .frame(height: Theme.panelRow)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(url.lastPathComponent)
            }
        }
        .padding(Theme.panelPad)
    }

    // MARK: The preview and the counter

    private var stage: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            ZStack {
                PreviewPlayer(editor: editor, span: span)
                    .padding(.horizontal, proxy.size.width * 0.14)
                    .padding(.vertical, height * 0.12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .offset(y: showsCounter ? -height : 0)

                SlideCounter(value: percent, size: height * Theme.exportCounterShare)
                    .padding(.trailing, Theme.panelPad * 4)
                    .padding(.bottom, Theme.panelPad * 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(y: showsCounter ? 0 : height)
            }
            .animation(Theme.exportEase, value: showsCounter)
        }
        .clipped()
    }

    // MARK: Menus

    private var sizeTitle: String {
        let pixels = session.settings(end: end).pixels(for: format)
        return "\(pixels.width) × \(pixels.height) px"
    }

    /// The sequence's own size, then the smaller ones it can be brought
    /// down to.
    private func sizeEntries() -> [MenuEntry] {
        ExportSettings.Size.allCases.compactMap { size in
            var settings = session.settings(end: end)
            settings.size = size
            let pixels = settings.pixels(for: format)
            if size != .full, pixels.height >= format.height { return nil }
            return .item("\(pixels.width) × \(pixels.height)" + (size == .full ? "   Sequence" : ""), checked: session.size == size) {
                session.size = size
            }
        }
    }

    private func formatEntries() -> [MenuEntry] {
        ExportSettings.Kind.allCases.map { kind in
            .item(kind.title, checked: session.kind == kind) { session.kind = kind }
        }
    }

    private var formatHelp: String {
        switch session.kind {
        case .h264: "H.264 in an MP4: small and plays anywhere. Always SDR: an HDR sequence is brought down to SDR"
        case .hevc: "HEVC in an MP4: smaller for its quality than H.264, and keeps HDR"
        case .proRes: "ProRes 422 HQ in a MOV: large, for other editing apps. Keeps HDR"
        }
    }

    private func rangeEntries() -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item("Whole sequence", checked: session.range == nil) { session.range = nil },
            .item("Part of the sequence", checked: session.range != nil) {
                if session.range == nil { session.range = .zero..<end }
            },
        ]
        if let selected = editor.selectedRange {
            entries += [.separator, .item("Selected clips") { session.range = selected }]
        }
        return entries
    }

    private func snapped(_ seconds: Double) -> Rational {
        Rational(seconds: max(seconds, 0), denominator: 60_000).floored(to: format.frameRate)
    }
}

// MARK: - The preview

/// The sequence at the playhead, as the export will draw it, with its play
/// button, progress through the range and time. It plays the editor's own
/// playhead, so the sound comes with it.
private struct PreviewPlayer: View {
    let editor: EditorModel
    let span: Range<Rational>

    var body: some View {
        let format = editor.sequence.format
        VStack(spacing: Theme.previewGap) {
            PreviewSurface(editor: editor)
                .aspectRatio(CGFloat(max(format.width, 1)) / CGFloat(max(format.height, 1)), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusControl))
            PreviewControls(editor: editor, span: span)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PreviewSurface: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> ViewerNSView { ViewerNSView(editor: editor, drivesClock: false) }
    func updateNSView(_ view: ViewerNSView, context: Context) {}
    static func dismantleNSView(_ view: ViewerNSView, coordinator: ()) { view.close() }
}

private struct PreviewControls: View {
    let editor: EditorModel
    let span: Range<Rational>

    @State private var hovering = false

    private var fraction: Double {
        let length = (span.upperBound - span.lowerBound).seconds
        return length > 0 ? min(max((editor.playhead - span.lowerBound).seconds / length, 0), 1) : 0
    }

    var body: some View {
        HStack(spacing: Theme.panelPad * 2) {
            Button(action: toggle) {
                IconView(editor.isPlaying ? .pause : .play, size: Theme.icon)
                    .foregroundStyle(Theme.inkPrimary)
                    .frame(width: Theme.previewButton, height: Theme.previewButton)
                    .background(Circle().fill(hovering ? Theme.fillHighlightStrong : Theme.fillHighlight))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .onHover { hovering = $0 }
            .help(editor.isPlaying ? "Pause (Space)" : "Play (Space)")

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fillHighlightStrong)
                    Capsule().fill(Theme.fillAccent)
                        .frame(width: max(Theme.progressBar, proxy.size.width * fraction))
                }
                .frame(height: Theme.progressBar)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let f = min(max(g.location.x / max(proxy.size.width, 1), 0), 1)
                    let length = span.upperBound - span.lowerBound
                    editor.isPlaying = false
                    editor.setPlayhead(span.lowerBound + Rational(seconds: f * length.seconds, denominator: 60_000))
                })
            }
            .frame(height: Theme.previewButton)

            Text(clock(editor.playhead.seconds))
                .font(ThemeFont.title)
                .monospacedDigit()
                .foregroundStyle(Theme.inkPrimary)
        }
    }

    /// Plays from the range's start when at its end or outside it.
    private func toggle() {
        if !editor.isPlaying,
           editor.playhead < span.lowerBound || editor.playhead >= span.upperBound - editor.rate.frameDuration {
            editor.setPlayhead(span.lowerBound)
        }
        editor.togglePlay()
    }

    /// Minutes and seconds, as a player reads them.
    private func clock(_ seconds: Double) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        return String(format: "%02d:%02d", whole / 60, whole % 60)
    }
}

// MARK: - The counter

/// The export's progress as a big number and a percent sign, counting as an
/// odometer does: each digit that changes rolls, the old one rising and
/// fading out while the new one rises into place, and the percent sign stays
/// still. The places roll together, from one number to the next, and a roll
/// always finishes; a number that changed meanwhile rolls in straight after.
private struct SlideCounter: View {
    let value: Int
    let size: CGFloat

    /// The number showing, which trails `value` while a roll is under way.
    @State private var shown: Int?
    @State private var rolling = false

    /// Never past 100, whatever the export reports.
    private var target: Int { min(max(value, 0), 100) }

    var body: some View {
        let digits = Array(String(shown ?? target))
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                // Places counted from the right, so the ones stay the ones.
                ForEach((0..<digits.count).reversed(), id: \.self) { place in
                    RollingDigit(digit: digits[digits.count - 1 - place], size: size)
                        .transition(Self.roll(size))
                }
            }
            Figures(text: "%", size: size)
        }
        .fixedSize()
        .onAppear { shown = target }
        .onChange(of: target) { _, _ in roll() }
    }

    static func roll(_ size: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .offset(y: size).combined(with: .opacity),
                    removal: .offset(y: -size).combined(with: .opacity))
    }

    private func roll() {
        guard !rolling, shown != target else { return }
        rolling = true
        withAnimation(Theme.counterEase, completionCriteria: .removed) {
            shown = target
        } completion: {
            rolling = false
            roll()
        }
    }
}

/// One place of the counter, rolling whenever its digit changes.
private struct RollingDigit: View {
    let digit: Character
    let size: CGFloat

    var body: some View {
        ZStack {
            Figures(text: String(digit), size: size)
                .id(digit)
                .transition(SlideCounter.roll(size))
        }
    }
}

/// A line of the thin display face with every digit in a box as wide as the
/// widest, so the number never shifts sideways as it counts.
private struct Figures: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let figures = ThemeFont.displayFigures(size, .extraLight)
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                Text(String(character))
                    .font(ThemeFont.display(size, .extraLight))
                    .foregroundStyle(Theme.inkPrimary)
                    .fixedSize()
                    .frame(width: character.isNumber ? ThemeFont.displayDigitWidth(size, .extraLight) : nil)
            }
        }
        .offset(y: figures.nudge)
        .frame(height: figures.height)
    }
}

// MARK: - While the panel is away

/// Twine's small card over the top of the viewer while an export runs with
/// the panel put away, with its progress and a way to stop it, and for a
/// few seconds after, a way to the file.
struct ExportStatus: View {
    let session: ExportSession

    var body: some View {
        Group {
            if let progress = session.progress {
                HStack(spacing: Theme.space8) {
                    ProgressTrack(value: progress)
                    Text("\(Int((progress * 100).rounded(.down)))%")
                        .font(ThemeFont.label)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(width: Theme.exportPercentWidth, alignment: .trailing)
                    IconButton(icon: .close, help: "Cancel export") { session.cancel() }
                }
                .help("Exporting")
            } else if let url = session.finished {
                HStack(spacing: Theme.space8) {
                    IconView(.check, size: Theme.iconRow)
                        .foregroundStyle(Theme.inkAccent)
                    Text(url.lastPathComponent)
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: Theme.exportNameWidth, alignment: .leading)
                    PanelButton(title: "Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        session.dismissFinished()
                    }
                    .fixedSize()
                    IconButton(icon: .close, help: "Dismiss") { session.dismissFinished() }
                }
            }
        }
        // At its natural width, so a short file name makes a short card.
        .fixedSize()
        .padding(.leading, Theme.panelPad)
        .padding(.trailing, Theme.barPad)
        .padding(.vertical, Theme.barPad)
        .floatingPanel()
    }
}

/// A thin bar filled with the accent up to `value`, from 0 to 1.
private struct ProgressTrack: View {
    let value: Double

    var body: some View {
        Capsule()
            .fill(Theme.fillHighlightStrong)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Theme.inkAccent)
                        .frame(width: max(Theme.progressBar, proxy.size.width * min(max(value, 0), 1)))
                }
            }
            .frame(width: Theme.cardWidth / 2, height: Theme.progressBar)
    }
}
