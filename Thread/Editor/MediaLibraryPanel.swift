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
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.mediaTile), spacing: Theme.space8)], spacing: Theme.space12) {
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
        .item("Show in Finder", disabled: ids.allSatisfy { editor.missing.contains($0) }) { editor.showInFinder(ids) },
        .separator,
        .item("Remove from Project", danger: true) { editor.removeMediaAsking(ids) },
    ]
}

/// A file as a tile: its picture (a sound's waveform glyph), its length and
/// colour on it, its name under it. Stand-in until the Media tile in Thread
/// DS is drawn.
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
        VStack(alignment: .leading, spacing: Theme.space4) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radiusControl).fill(Theme.fillHighlight)
                picture
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusControl))
            }
            .aspectRatio(Theme.mediaTileAspect, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) {
                if let length = Optional(MediaText.length(asset)), !length.isEmpty {
                    Text(length)
                        .font(ThemeFont.micro)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary)
                        .padding(.horizontal, Theme.space4)
                        .padding(.vertical, Theme.space1)
                        .background(Theme.surfaceRaised.opacity(0.85), in: RoundedRectangle(cornerRadius: Theme.radiusRow))
                        .padding(Theme.space4)
                }
            }
            .overlay(alignment: .topLeading) {
                if let colour = asset.info.colour, asset.kind == .video, colour.dynamicRange.isHDR {
                    ColourBadge(range: colour.dynamicRange, detail: MediaText.colourDetail(colour))
                        .padding(Theme.space4)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .strokeBorder(selected ? Theme.borderFocus : hovering ? Theme.borderControl : .clear,
                                  lineWidth: selected ? Theme.line : Theme.hairline)
            }
            Text(asset.name)
                .font(ThemeFont.label)
                .foregroundStyle(missing ? Theme.inkDanger : Theme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var picture: some View {
        if asset.kind != .audio, let url = editor.url(of: asset),
           let image = { _ = editor.previews.generation; return editor.previews.picture(url, kind: asset.kind) }() {
            Image(decorative: image, scale: 2)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            IconView(asset.kind.icon, size: Theme.icon)
                .foregroundStyle(Theme.inkTertiary)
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
