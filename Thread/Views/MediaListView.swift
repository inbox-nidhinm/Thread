import SwiftUI
import Theme
import ThreadModel

/// Every file in the project, with the facts read from it.
struct MediaListView: View {
    @Bindable var model: ProjectModel

    var body: some View {
        Table(model.project.media, selection: $model.selection) {
            TableColumn("Name") { asset in
                HStack(spacing: Theme.space6) {
                    IconView(asset.kind.icon, size: Theme.iconRow)
                        .foregroundStyle(Theme.inkSecondary)
                    Text(asset.name)
                        .foregroundStyle(model.missing.contains(asset.id) ? Theme.inkTertiary : Theme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(asset.originalPath)
            }
            .width(min: Theme.mediaNameColumn, ideal: Theme.mediaNameColumn, max: Theme.mediaNameColumnMax)

            TableColumn("Length") { asset in
                Text(Self.length(asset)).monospacedDigit()
            }
            .width(Theme.mediaColumn)

            TableColumn("Size") { asset in
                Text(asset.info.pixelWidth.map { "\($0) × \(asset.info.pixelHeight ?? 0)" } ?? "")
                    .monospacedDigit()
            }
            .width(Theme.mediaColumn)

            TableColumn("Rate") { asset in
                Text(asset.info.frameRate.map(\.description) ?? "").monospacedDigit()
            }
            .width(Theme.mediaColumn)

            TableColumn("Colour") { asset in
                if let colour = asset.info.colour, asset.kind == .video {
                    ColourBadge(range: colour.dynamicRange, detail: Self.colourDetail(colour))
                }
            }
            .width(Theme.mediaColumn)

            TableColumn("Codec") { asset in
                Text(asset.info.codec.map(Self.codecName) ?? "")
            }
            .width(Theme.mediaColumn)

            TableColumn("Sound") { asset in
                Text(Self.sound(asset.info))
            }
            .width(Theme.mediaWideColumn)

            TableColumn("Where") { asset in
                Text(Self.place(asset, missing: model.missing.contains(asset.id)))
                    .foregroundStyle(model.missing.contains(asset.id) ? Theme.inkDanger : Theme.inkSecondary)
                    .help(model.url(of: asset)?.path ?? "The file could not be found. It was last at \(Self.lastPath(asset)).")
            }
            .width(Theme.mediaWideColumn)
        }
        .font(ThemeFont.label)
        .contextMenu(forSelectionType: UUID.self) { ids in
            Button("Show in Finder") { model.showInFinder(ids) }
                .disabled(ids.allSatisfy { model.missing.contains($0) })
            Divider()
            Button("Remove from Project") {
                model.selection = ids
                model.removeSelected()
            }
        } primaryAction: { ids in
            model.showInFinder(ids)
        }
        .onDeleteCommand { model.removeSelected() }
    }

    static func length(_ asset: MediaAsset) -> String {
        guard let duration = asset.info.duration else { return "" }
        if let rate = asset.info.frameRate { return Timecode.string(duration, rate: rate) }
        return Timecode.clock(duration)
    }

    static func sound(_ info: MediaInfo) -> String {
        guard let channels = info.audioChannels, channels > 0 else { return "" }
        let name = channels == 1 ? "Mono" : channels == 2 ? "Stereo" : "\(channels) ch"
        guard let rate = info.sampleRate else { return name }
        return "\(name), \(rate.truncatingRemainder(dividingBy: 1000) == 0 ? String(format: "%.0f", rate / 1000) : String(format: "%.1f", rate / 1000)) kHz"
    }

    static func place(_ asset: MediaAsset, missing: Bool) -> String {
        if missing { return "Missing" }
        return asset.storage.isCopied ? "In project" : "Linked"
    }

    static func lastPath(_ asset: MediaAsset) -> String {
        switch asset.storage {
        case .linked(let file): file.path
        case .copied(let relative): relative
        }
    }

    static func codecName(_ code: String) -> String {
        switch code {
        case "avc1", "avc3": "H.264"
        case "hvc1", "hev1": "HEVC"
        case "apco": "ProRes Proxy"
        case "apcs": "ProRes LT"
        case "apcn": "ProRes 422"
        case "apch": "ProRes HQ"
        case "ap4h": "ProRes 4444"
        case "ap4x": "ProRes XQ"
        case "av01": "AV1"
        default: code
        }
    }

    static func colourDetail(_ colour: ColourInfo) -> String {
        var parts: [String] = []
        if let p = colour.primaries { parts.append("Primaries \(p)") }
        if let t = colour.transfer { parts.append("transfer \(t)") }
        if let m = colour.matrix { parts.append("matrix \(m)") }
        if let b = colour.bitDepth { parts.append("\(b)-bit") }
        return parts.isEmpty ? "Not tagged" : parts.joined(separator: ", ")
    }
}

/// SDR, or HDR in the accent so it stands out in a long list.
struct ColourBadge: View {
    let range: DynamicRange
    let detail: String

    var body: some View {
        Text(range.label)
            .font(ThemeFont.unit)
            .foregroundStyle(range.isHDR ? Theme.inkOnAccent : Theme.inkSecondary)
            .padding(.horizontal, Theme.space4)
            .padding(.vertical, Theme.space1)
            .background(range.isHDR ? Theme.fillAccent : Theme.fillHighlight, in: RoundedRectangle(cornerRadius: Theme.radiusRow))
            .help(detail)
    }
}

extension MediaKind {
    var icon: Icon {
        switch self {
        case .video: .video
        case .audio: .audio
        case .image: .image
        }
    }
}
