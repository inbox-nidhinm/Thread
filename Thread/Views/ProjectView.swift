import SwiftUI
import Theme
import ThreadModel
import UniformTypeIdentifiers

/// The project window: its name and settings along the top, the media list,
/// and a status line at the foot.
struct ProjectView: View {
    @Bindable var model: ProjectModel
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            bar
            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)
            MediaListView(model: model)
                .overlay {
                    if isDropTarget {
                        RoundedRectangle(cornerRadius: Theme.radiusPanel)
                            .strokeBorder(Theme.inkAccent, lineWidth: Theme.lineHeavy)
                            .padding(Theme.space8)
                            .allowsHitTesting(false)
                    }
                }
            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)
            status
        }
        .background(Theme.surfaceGround)
        .onDrop(of: [.fileURL], isTargeted: $isDropTarget) { providers in
            Task { await model.importFiles(Self.urls(from: providers)) }
            return true
        }
    }

    private var bar: some View {
        HStack(spacing: Theme.space12) {
            Text(model.name)
                .font(ThemeFont.title)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
            Spacer(minLength: Theme.space16)
            Picker("Media files", selection: Binding(get: { model.project.settings.mediaFiles }, set: { model.setMediaFiles($0) })) {
                Text("Leave in place").tag(MediaFilesMode.leaveInPlace)
                Text("Copy into project").tag(MediaFilesMode.copyIntoProject)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.work != nil)
            .help("Where imported files are kept. Copy into project puts every file in this project's folder, in Media/Video, Media/Audio and Media/Images.")
            Button {
                model.chooseFilesToImport(for: NSApp.keyWindow)
            } label: {
                Label { Text("Import") } icon: { IconView(.plus, size: Theme.iconRow) }
            }
            .disabled(model.work != nil)
            .help("Import videos, sounds and pictures (Command-I)")
        }
        .padding(.leading, Theme.trafficLightsInset)
        .padding(.trailing, Theme.panelPad)
        .frame(height: Theme.projectBar)
    }

    private var status: some View {
        HStack(spacing: Theme.space8) {
            if let work = model.work {
                ProgressView().controlSize(.small)
                Text(work)
            } else if let notice = model.notice {
                Text(notice).foregroundStyle(Theme.inkSecondaryStrong).lineLimit(1).truncationMode(.middle).help(notice)
            }
            Spacer(minLength: Theme.space8)
            Text(summary)
        }
        .font(ThemeFont.caption)
        .foregroundStyle(Theme.inkSecondary)
        .padding(.horizontal, Theme.panelPad)
        .frame(height: Theme.statusBar)
    }

    /// "12 files, 3 HDR, 1 missing".
    private var summary: String {
        let media = model.project.media
        guard !media.isEmpty else { return "" }
        var parts = [media.count == 1 ? "1 file" : "\(media.count) files"]
        let hdr = media.filter { $0.info.colour?.dynamicRange.isHDR == true }.count
        if hdr > 0 { parts.append("\(hdr) HDR") }
        if !model.missing.isEmpty { parts.append("\(model.missing.count) missing") }
        return parts.joined(separator: ", ")
    }

    private static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                urls.append(url)
            } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) {
                urls.append(url)
            }
        }
        return urls
    }
}
