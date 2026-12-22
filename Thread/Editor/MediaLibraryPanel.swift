import SwiftUI
import Theme
import ThreadModel

/// The left panel: every file in the project, as tiles or a list, to drag
/// onto the timeline. Import brings more in; files dropped here from the
/// Finder come in too.
struct MediaLibraryPanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            header
            PanelDivider()
            if editor.project.media.isEmpty {
                empty
            } else {
                ScrollView {
                    if editor.libraryShowsList { list } else { tiles }
                }
                .contentShape(Rectangle())
                .onTapGesture { editor.selectedMedia = [] }
            }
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
        .dropDestination(for: URL.self) { urls, _ in
            editor.importFiles(urls)
            return true
        }
    }

    private var header: some View {
        HStack(spacing: Theme.space6) {
            Text("Media")
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkPrimary)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ViewModeButton(icon: .group, title: "Tiles", help: "Show as tiles", on: !editor.libraryShowsList) {
                    editor.libraryShowsList = false
                }
                ViewModeButton(icon: .textAlignLeft, title: "List", help: "Show as a list", on: editor.libraryShowsList) {
                    editor.libraryShowsList = true
                }
            }
            .background(Capsule().fill(Theme.surfaceSunken))
            .overlay(Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline))
            .animation(Theme.hoverGlide, value: editor.libraryShowsList)
            IconButton(icon: .fileImport, help: "Import Media (⌘I)") { editor.chooseFilesToImport() }
                .disabled(editor.work != nil)
        }
        .padding(.horizontal, Theme.panelPad)
        .frame(height: Theme.barRow)
    }

    private var empty: some View {
        VStack(spacing: Theme.space12) {
            IconView(.fileImport, size: Theme.icon)
                .foregroundStyle(Theme.inkTertiary)
            PillButton(title: "Import Media", icon: nil, kind: .outline) { editor.chooseFilesToImport() }
                .disabled(editor.work != nil)
                .help("Videos, sounds and pictures. Files can also be dropped here or on the timeline.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Tiles

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.mediaTile), spacing: Theme.space8)], spacing: Theme.space8) {
            ForEach(editor.project.media) { asset in
                MediaTile(asset: asset, editor: editor)
            }
        }
        .padding(Theme.panelPad)
    }

    // MARK: List

    private var list: some View {
        LazyVStack(spacing: 0) {
            ForEach(editor.project.media) { asset in
                MediaRow(asset: asset, editor: editor)
            }
        }
        .padding(.vertical, Theme.space4)
    }

    /// How many files cannot be found, and the way to find them.
    private var missing: some View {
        HStack(spacing: Theme.space8) {
            Text(editor.missing.count == 1 ? "1 file missing" : "\(editor.missing.count) files missing")
                .foregroundStyle(Theme.inkDanger)
            Spacer(minLength: 0)
            PillButton(title: "Locate\u{2026}") { editor.locate(editor.firstMissing(of: editor.selectedMedia) ?? editor.firstMissing()) }
                .help("Choose a missing file, or a folder to look in. Others that moved with it are found too.")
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
        .help("Small copies of the videos, quicker for the viewer to read. Making them waits while the project plays.")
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
        editor.missing.contains(asset.id)
            ? .item("Locate\u{2026}", disabled: editor.work != nil) { editor.locate(asset.id) }
            : .item("Show in Finder", disabled: ids.allSatisfy { editor.missing.contains($0) }) { editor.showInFinder(ids) },
        .separator,
        .item("Remove from Project", danger: true) { editor.removeMediaAsking(ids) },
    ]
}

/// A file as a tile: Thread DS's Media tile (approved 22 December 2026).
/// Its picture, or its sound as a waveform; under it the name, and the
/// length or picture size with an HDR badge.
private struct MediaTile: View {
    let asset: MediaAsset
    @Bindable var editor: EditorModel
    @State private var hovering = false

    var body: some View {
        let selected = editor.selectedMedia.contains(asset.id)
        let missing = editor.missing.contains(asset.id)
        Button { pick(asset, in: editor) } label: { tile(selected: selected, missing: missing) }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .onDrag { dragItem(asset, in: editor) }
            .rightClickMenu { menu(for: asset, in: editor) }
            .help(missing ? "The file could not be found. It was last at \(MediaText.lastPath(asset))." : asset.originalPath)
    }

    private func tile(selected: Bool, missing: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            thumbnail(missing: missing)
            VStack(alignment: .leading, spacing: Theme.space2) {
                Text(asset.name)
                    .font(ThemeFont.labelMedium)
                    .foregroundStyle(missing ? Theme.inkSecondary : Theme.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: Theme.space4) {
                    Text(missing ? "File missing" : detail)
                        .font(ThemeFont.caption)
                        .monospacedDigit()
                        .foregroundStyle(missing ? Theme.inkDanger : Theme.inkSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if !missing, let colour = asset.info.colour, asset.kind == .video, colour.dynamicRange.isHDR {
                        ColourBadge(range: colour.dynamicRange, detail: MediaText.colourDetail(colour))
                    }
                }
                .frame(height: Theme.badgeHeight)
            }
            .padding(.horizontal, Theme.space2)
            .padding(.bottom, Theme.space2)
        }
        .padding(Theme.space4)
        .frame(width: Theme.mediaTile)
        .background(selected ? Theme.fillAccentHighlight : hovering ? Theme.fillHighlight : .clear,
                    in: RoundedRectangle(cornerRadius: Theme.radiusCard))
        .contentShape(Rectangle())
    }

    /// The length as timecode, or a picture's size.
    private var detail: String {
        if asset.kind == .image, let w = asset.info.pixelWidth, let h = asset.info.pixelHeight { return "\(w) × \(h)" }
        return MediaText.length(asset)
    }

    private func thumbnail(missing: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusWell)
        return ZStack {
            if missing {
                shape.fill(Theme.fillDangerHighlight)
                IconView(.info, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkDanger)
            } else if asset.kind == .audio {
                shape.fill(Theme.fillClipAudio)
                waveform
                    .padding(.horizontal, Theme.space8)
            } else {
                shape.fill(Theme.fillHighlight)
                picture
            }
        }
        .aspectRatio(Theme.mediaTileAspect, contentMode: .fit)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.borderHairline, lineWidth: Theme.hairline))
    }

    @ViewBuilder private var picture: some View {
        if let url = editor.url(of: asset),
           let image = { _ = editor.previews.generation; return editor.previews.picture(url, kind: asset.kind) }() {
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

/// A file as a row of the list: its kind, name and length.
private struct MediaRow: View {
    let asset: MediaAsset
    @Bindable var editor: EditorModel
    @State private var hovering = false

    var body: some View {
        let selected = editor.selectedMedia.contains(asset.id)
        let missing = editor.missing.contains(asset.id)
        Button { pick(asset, in: editor) } label: { row(selected: selected, missing: missing) }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .onDrag { dragItem(asset, in: editor) }
            .rightClickMenu { menu(for: asset, in: editor) }
            .help(missing ? "The file could not be found. It was last at \(MediaText.lastPath(asset))." : asset.originalPath)
    }

    private func row(selected: Bool, missing: Bool) -> some View {
        HStack(spacing: Theme.space6) {
            IconView(asset.kind.icon, size: Theme.iconRow)
                .foregroundStyle(Theme.inkSecondary)
            Text(asset.name)
                .foregroundStyle(missing ? Theme.inkDanger : Theme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let colour = asset.info.colour, asset.kind == .video, colour.dynamicRange.isHDR {
                ColourBadge(range: colour.dynamicRange, detail: MediaText.colourDetail(colour))
            }
            Text(MediaText.length(asset))
                .monospacedDigit()
                .foregroundStyle(Theme.inkSecondary)
        }
        .font(ThemeFont.label)
        .padding(.horizontal, Theme.space8)
        .frame(height: Theme.panelRow)
        .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
            .fill(selected ? Theme.timelineRowSelected : hovering ? Theme.fillHighlight : .clear))
        .padding(.horizontal, Theme.space4)
        .contentShape(Rectangle())
    }
}
