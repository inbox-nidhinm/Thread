import SwiftUI
import Theme
import ThreadModel

/// How a file's facts read in the library and the inspector.
enum MediaText {
    static func length(_ asset: MediaAsset) -> String {
        guard let duration = asset.info.duration else { return "" }
        if let rate = asset.info.frameRate { return Timecode.string(duration, rate: rate) }
        return Timecode.clock(duration)
    }

    /// The length without its hours, where there are none, for a place too
    /// narrow for all of it.
    static func shortLength(_ asset: MediaAsset) -> String {
        let full = length(asset)
        return full.hasPrefix("00:") && full.count == 11 ? String(full.dropFirst(3)) : full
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

    /// Thread DS's Badge (Word, Neutral): HDR, its kind in the tooltip.
    var body: some View {
        Text(range.isHDR ? "HDR" : range.label)
            .font(ThemeFont.unit)
            .foregroundStyle(Theme.inkSecondaryStrong)
            .padding(.horizontal, Theme.space6)
            .frame(minWidth: Theme.badgeHeight, minHeight: Theme.badgeHeight)
            .background(Theme.fillHighlightStrong, in: Capsule())
            .help(detail)
    }
}

extension MediaKind {
    var icon: Icon {
        switch self {
        case .video: .video
        case .audio: .audio
        case .image: .image
        case .twine: .easing
        }
    }
}
