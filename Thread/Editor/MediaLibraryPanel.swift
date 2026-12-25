import SwiftUI
import Theme
import ThreadModel

/// The left panel: every file in the project, as tiles or a list, to drag
/// onto the timeline, and under them the transitions, to drag onto a clip.
/// Each folds. Import, at the files' foot, brings more in; files dropped here
/// from the Finder come in too.
struct MediaLibraryPanel: View {
    @Bindable var editor: EditorModel
    /// The file under the pointer: one for the whole library, so no two are
    /// ever lit at once.
    @State private var hovered: UUID?

    var body: some View {
        VStack(spacing: 0) {
            ProjectTitle(editor: editor)
            PanelDivider()
            header
            if editor.libraryFolds.contains(.media) {
                EmptyView()
            } else if editor.project.media.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        if editor.libraryShowsList { list } else { tiles }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editor.selectedMedia = [] }
                    .onChange(of: editor.revealedMedia, initial: true) { _, id in
                        guard let id else { return }
                        proxy.scrollTo(id)
                        editor.revealedMedia = nil
                    }
                }
                // An empty library has the button in its middle.
                PanelDivider()
                importButton
            }
            PanelDivider()
            SectionHeader(title: "Transitions", isOpen: !editor.libraryFolds.contains(.transitions)) {
                editor.libraryFolds.formSymmetricDifference([.transitions])
            }
            .accessibilityValue(editor.libraryFolds.contains(.transitions) ? "Closed" : "Open")
            .frame(height: Theme.barRow)
            if !editor.libraryFolds.contains(.transitions) {
                TransitionLibrary(editor: editor)
            }
            // The open files take what room is left; folded, nothing does.
            if editor.libraryFolds.contains(.media) { Spacer(minLength: 0) }
            if editor.work != nil || editor.notice != nil {
                PanelDivider()
                status
            }
            if !editor.missing.isEmpty, editor.work == nil {
                PanelDivider()
                missing
            }
            if let making = ProxyLibrary.shared.making(for: editor.proxyKey) {
                PanelDivider()
                proxies(making)
            }
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            editor.importFiles(urls)
            return true
        }
    }

    private var header: some View {
        let isOpen = !editor.libraryFolds.contains(.media)
        return SectionHeader(title: "Media", isOpen: isOpen) { editor.libraryFolds.formSymmetricDifference([.media]) }
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .overlay(alignment: .trailing) {
                // Clear of the chevron.
                if isOpen { viewSwitch.padding(.trailing, Theme.panelPad + Theme.iconRow + Theme.space8) }
            }
            .frame(height: Theme.barRow)
    }

    private var viewSwitch: some View {
        SegmentRow(selection: editor.libraryShowsList, options: [false, true],
                   title: { $0 ? "List view" : "Tile view" }, icon: { $0 ? .textAlignLeft : .group },
                   height: Theme.mediaViewTab, iconSize: Theme.mediaViewIcon) {
            editor.libraryShowsList = $0
        }
        .frame(width: Theme.mediaViewTab * 2)
    }

    private var importButton: some View {
        PillButton(title: "Import media", icon: .fileImport, kind: .outline, wide: true, disabled: editor.work != nil, small: true) {
            editor.chooseFilesToImport()
        }
        .tip("Import Media (⌘I)")
        .padding(Theme.panelPad)
    }

    private var empty: some View {
        VStack(spacing: Theme.space12) {
            IconView(.fileImport, size: Theme.icon)
                .foregroundStyle(Theme.inkTertiary)
            PillButton(title: "Import media", icon: nil, kind: .outline) { editor.chooseFilesToImport() }
                .disabled(editor.work != nil)
                .tip("Import Media (⌘I)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Tiles

    private var tiles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.space8), count: 2), spacing: Theme.space8) {
            ForEach(editor.project.media) { asset in
                MediaTile(asset: asset, editor: editor, hovered: $hovered)
            }
        }
        // The header above has room of its own under its words.
        .padding([.horizontal, .bottom], Theme.panelPad)
    }

    // MARK: List

    private var list: some View {
        LazyVStack(spacing: Theme.space4) {
            ForEach(editor.project.media) { asset in
                MediaRow(asset: asset, editor: editor, hovered: $hovered)
            }
        }
        .padding([.horizontal, .bottom], Theme.space8)
    }

    /// How many files cannot be found, and the way to find them.
    private var missing: some View {
        HStack(spacing: Theme.space8) {
            Text(editor.missing.count == 1 ? "1 file missing" : "\(editor.missing.count) files missing")
                .foregroundStyle(Theme.inkDanger)
            Spacer(minLength: 0)
            PillButton(title: "Locate\u{2026}") { editor.locate(editor.firstMissing(of: editor.selectedMedia) ?? editor.firstMissing()) }
        }
        .font(ThemeFont.label)
        .padding(.leading, Theme.panelPad)
        .padding(.trailing, Theme.space8)
        .padding(.vertical, Theme.space6)
    }

    /// The proxies being made, under everything else the panel says.
    private func proxies(_ making: (done: Int, of: Int)) -> some View {
        HStack(spacing: Theme.space8) {
            ProgressView().controlSize(.small)
            Text("Making proxies, \(making.done + 1) of \(making.of)")
            Spacer(minLength: 0)
            Text("\(Int(ProxyLibrary.shared.progress * 100))%")
                .monospacedDigit()
        }
        .font(ThemeFont.label)
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, Theme.panelPad)
        .padding(.vertical, Theme.space6)
    }

    private var status: some View {
        HStack(spacing: Theme.space8) {
            if let work = editor.work {
                ProgressView().controlSize(.small)
                Text(work)
            } else if let notice = editor.notice {
                Text(notice).lineLimit(4)
                Spacer(minLength: 0)
                IconButton(icon: .close, help: "Dismiss") { editor.notice = nil }
            }
            Spacer(minLength: 0)
        }
        .font(ThemeFont.label)
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, Theme.panelPad)
        .padding(.vertical, Theme.space6)
    }
}

/// Picks a file in the library: a click alone, Command or Shift adds.
@MainActor
private func pick(_ asset: MediaAsset, in editor: EditorModel) {
    editor.focus = .library
    let flags = NSEvent.modifierFlags
    if flags.contains(.command) || flags.contains(.shift) {
        if editor.selectedMedia.contains(asset.id) { editor.selectedMedia.remove(asset.id) } else { editor.selectedMedia.insert(asset.id) }
    } else {
        editor.selectedMedia = [asset.id]
    }
}

/// What dragging a file carries: it and the others picked with it.
@MainActor
private func dragItem(_ asset: MediaAsset, in editor: EditorModel) -> NSItemProvider {
    let ids = editor.selectedMedia.contains(asset.id)
        ? editor.project.media.map(\.id).filter(editor.selectedMedia.contains) : [asset.id]
    return NSItemProvider(object: MediaDrag.text(ids) as NSString)
}

@MainActor
private func menu(for asset: MediaAsset, in editor: EditorModel) -> [MenuEntry] {
    let ids = editor.selectedMedia.contains(asset.id) ? editor.selectedMedia : [asset.id]
    return [
        .item("Append to Timeline", shortcut: "E") { editor.append(editor.project.media.map(\.id).filter(ids.contains)) },
        .separator,
    ] + (asset.kind == .twine && !editor.missing.contains(asset.id) ? [.item("Open in Twine") { editor.openInTwine(asset.id) }] : []) + [
        editor.missing.contains(asset.id)
            ? .item("Locate\u{2026}", disabled: editor.work != nil) { editor.locate(asset.id) }
            : .item("Show in Finder", disabled: ids.allSatisfy { editor.missing.contains($0) }) { editor.showInFinder(ids) },
        .separator,
        .item("Remove from Project", danger: true) { editor.removeMediaAsking(ids) },
    ]
}

/// What a file answers to, as a tile or a row: a click to pick it, the
/// pointer, a drag to the timeline and its menu.
private struct MediaActions: ViewModifier {
    let asset: MediaAsset
    let editor: EditorModel
    @Binding var hovered: UUID?

    func body(content: Content) -> some View {
        Button { pick(asset, in: editor) } label: { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { hovered = asset.id } else if hovered == asset.id { hovered = nil }
            }
            .onDrag { dragItem(asset, in: editor) }
            .rightClickMenu { menu(for: asset, in: editor) }
            .tip(((editor.missing.contains(asset.id) ? MediaText.lastPath(asset) : asset.originalPath) as NSString).abbreviatingWithTildeInPath)
    }
}

/// A file as a tile: Weave DS's Media tile (approved 22 December 2026).
/// Its picture, or its sound as a waveform; under it the name, and the
/// length or picture size with an HDR badge.
private struct MediaTile: View {
    let asset: MediaAsset
    let editor: EditorModel
    @Binding var hovered: UUID?

    var body: some View {
        let selected = editor.selectedMedia.contains(asset.id)
        VStack(alignment: .leading, spacing: Theme.space6) {
            MediaPicture(asset: asset, editor: editor)
            MediaCaption(asset: asset, missing: editor.missing.contains(asset.id))
                .padding(.horizontal, Theme.space2)
                .padding(.bottom, Theme.space2)
        }
        .padding(Theme.space4)
        .background(selected ? Theme.fillAccentHighlight : hovered == asset.id ? Theme.fillHighlight : .clear,
                    in: RoundedRectangle(cornerRadius: Theme.radiusTile))
        .modifier(MediaActions(asset: asset, editor: editor, hovered: $hovered))
    }
}

/// A file as a row of the list: a small picture, then its name over its
/// length (the user, 22 December 2026).
private struct MediaRow: View {
    let asset: MediaAsset
    let editor: EditorModel
    @Binding var hovered: UUID?

    var body: some View {
        let selected = editor.selectedMedia.contains(asset.id)
        HStack(spacing: Theme.space8) {
            MediaPicture(asset: asset, editor: editor)
                .frame(width: Theme.mediaRowPicture)
            MediaCaption(asset: asset, missing: editor.missing.contains(asset.id))
        }
        .padding(Theme.space4)
        .background(selected ? Theme.fillAccentHighlight : hovered == asset.id ? Theme.fillHighlight : .clear,
                    in: RoundedRectangle(cornerRadius: Theme.radiusTile))
        .modifier(MediaActions(asset: asset, editor: editor, hovered: $hovered))
    }
}

/// A file's name, over its length or picture size and an HDR badge.
private struct MediaCaption: View {
    let asset: MediaAsset
    let missing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Text(asset.name)
                .font(ThemeFont.labelMedium)
                .foregroundStyle(missing ? Theme.inkSecondary : Theme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: Theme.space4) {
                Text(detail)
                .font(ThemeFont.caption)
                .monospacedDigit()
                .foregroundStyle(missing ? Theme.inkDanger : Theme.inkSecondary)
                .lineLimit(1)
                Spacer(minLength: 0)
                if !missing, let colour = asset.info.colour, asset.kind == .video, colour.dynamicRange.isHDR {
                    ColourBadge(range: colour.dynamicRange, detail: MediaText.colourDetail(colour))
                        .fixedSize()
                }
            }
            .frame(height: Theme.badgeHeight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The length as timecode, or a picture's size.
    private var detail: String {
        if missing { return "File missing" }
        if asset.kind == .image, let w = asset.info.pixelWidth, let h = asset.info.pixelHeight { return "\(w) × \(h)" }
        return MediaText.length(asset)
    }
}

/// A file's picture, or its sound as a waveform, 16 to 9. What does not fit
/// that shape is cut off, for the pointer too: laid over the shape rather
/// than beside it, so a tall or very wide video never widens its tile or
/// lies over the ones around it, taking their hover.
///
/// The pointer moving across a video's scrubs it: the left edge is its start,
/// the right its end (the user, 22 December 2026). It rests on its first
/// picture.
private struct MediaPicture: View {
    let asset: MediaAsset
    let editor: EditorModel
    /// Which of the video's moments the pointer is over.
    @State private var step: Int?

    var body: some View {
        let missing = editor.missing.contains(asset.id)
        let shape = RoundedRectangle(cornerRadius: Theme.radiusTilePicture)
        shape
            .fill(missing ? Theme.fillDangerHighlight : asset.kind == .audio ? Theme.fillClipAudio : Theme.fillHighlight)
            .aspectRatio(Theme.mediaTileAspect, contentMode: .fit)
            .overlay {
                if missing {
                    IconView(.info, size: Theme.iconRow)
                        .foregroundStyle(Theme.inkDanger)
                } else if asset.kind == .audio {
                    waveform.padding(.horizontal, Theme.space4)
                } else {
                    picture
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.borderHairline, lineWidth: Theme.hairline))
            .allowsHitTesting(false)
            .overlay { if !missing, asset.kind == .video || asset.kind == .twine { scrubber } }
    }

    /// Takes the pointer over exactly the shape, never what is cut off it.
    private var scrubber: some View {
        GeometryReader { box in
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let point): scrub(to: point.x / max(box.size.width, 1))
                    case .ended: endScrub()
                    }
                }
                .onDisappear { endScrub() }
        }
    }

    private func scrub(to share: CGFloat) {
        guard let url = editor.viewerURL(of: asset), let length = asset.info.duration?.seconds, length > 0 else { return }
        let steps = MediaPreviews.scrubSteps
        let now = min(max(Int(share * CGFloat(steps)), 0), steps - 1)
        if step != now { step = now }
        editor.previews.scrub(url, step: now, length: length)
    }

    private func endScrub() {
        step = nil
        if let url = editor.viewerURL(of: asset) { editor.previews.endScrub(url) }
    }

    /// The moment under the pointer, once any of the video is read.
    private var scrubbed: CGImage? {
        guard let step, let url = editor.viewerURL(of: asset) else { return nil }
        _ = editor.previews.scrubGeneration
        return editor.previews.scrubPicture(url, step: step)
    }

    @ViewBuilder private var picture: some View {
        if let url = editor.url(of: asset),
           let image = { _ = editor.previews.generation; return scrubbed ?? editor.previews.picture(url, kind: asset.kind) }() {
            Image(decorative: image, scale: 2)
                .resizable()
                .aspectRatio(contentMode: .fill)
        }
    }

    /// The whole sound, as bars in ink/waveform.
    @ViewBuilder private var waveform: some View {
        if let url = editor.url(of: asset),
           let wave = { _ = editor.previews.generation; return editor.previews.waveform(url) }() {
            Canvas { context, size in
                let step = Theme.line + Theme.hairline
                let bars = max(Int(size.width / step), 1)
                let per = max(wave.peaks.count / bars, 1)
                var path = Path()
                for bar in 0..<bars {
                    let from = bar * per
                    guard from < wave.peaks.count else { break }
                    let peak = wave.peaks[from..<min(from + per, wave.peaks.count)].max() ?? 0
                    // On a decibel scale from -60 dB, as on the timeline.
                    let level = peak > 0 ? max(0, (20 * log10(Double(peak)) + 60) / 60) : 0
                    let h = max(CGFloat(level) * size.height * 0.7, Theme.hairline)
                    path.addRect(CGRect(x: CGFloat(bar) * step, y: (size.height - h) / 2, width: Theme.hairline * 2, height: h))
                }
                context.fill(path, with: .color(Theme.inkWaveform))
            }
        }
    }
}
