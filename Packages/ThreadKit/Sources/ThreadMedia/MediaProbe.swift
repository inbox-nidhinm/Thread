@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import ThreadModel
import ThreadTwine
import UniformTypeIdentifiers

public enum MediaProbeError: LocalizedError, Equatable {
    case notMedia(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notMedia(let name): "\(name) is not a video, sound, picture or Twine project Thread can read."
        case .unreadable(let name): "\(name) could not be read."
        }
    }
}

/// Reads what a file is and its facts: length, picture size, frame rate,
/// codec, sound, and how its colour is tagged.
public enum MediaProbe {
    /// The kind of media a file is, judged by its type, or nil.
    public static func kind(of url: URL) -> MediaKind? {
        if TwineProject.isProject(url) { return .twine }
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .image }
        return nil
    }

    public static func info(of url: URL) async throws -> (MediaKind, MediaInfo) {
        let name = url.lastPathComponent
        guard let kind = kind(of: url) else { throw MediaProbeError.notMedia(name) }
        switch kind {
        case .image:
            return (.image, try imageInfo(url, name: name))
        case .twine:
            return (.twine, try TwineProject(url).info)
        case .video, .audio:
            let info = try await movieInfo(url, name: name)
            // A movie file with no picture is a sound, whatever its extension.
            let actual: MediaKind = info.pixelWidth == nil ? .audio : .video
            guard actual == .video || info.hasSound else { throw MediaProbeError.notMedia(name) }
            return (actual, info)
        }
    }

    static func imageInfo(_ url: URL, name: String) throws -> MediaInfo {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            throw MediaProbeError.unreadable(name)
        }
        let depth = props[kCGImagePropertyDepth] as? Int
        return MediaInfo(pixelWidth: width, pixelHeight: height, colour: ColourInfo(bitDepth: depth))
    }

    static func movieInfo(_ url: URL, name: String) async throws -> MediaInfo {
        let asset = AVURLAsset(url: url)
        let duration: CMTime
        let videoTracks: [AVAssetTrack]
        let audioTracks: [AVAssetTrack]
        do {
            duration = try await asset.load(.duration)
            videoTracks = try await asset.loadTracks(withMediaType: .video)
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw MediaProbeError.unreadable(name)
        }
        guard duration.isNumeric, duration.value > 0 else { throw MediaProbeError.unreadable(name) }

        var info = MediaInfo(duration: Rational(duration.value, Int64(duration.timescale)))

        if let video = videoTracks.first {
            let (size, transform, minFrame, nominalRate, descriptions, segments) = try await video.load(.naturalSize, .preferredTransform, .minFrameDuration, .nominalFrameRate, .formatDescriptions, .segments)
            // The picture's length counted in its own media timescale is
            // exact. The movie's is rounded to the movie's timescale (often
            // 600, as on iPhone, which cannot hold 1001/24000).
            if let exact = Self.mediaDuration(segments) { info.duration = exact }
            // A phone clip shot upright is stored sideways with a turn to
            // apply; its size is reported as it shows.
            let shown = size.applying(transform)
            info.pixelWidth = Int(abs(shown.width).rounded())
            info.pixelHeight = Int(abs(shown.height).rounded())
            info.frameRate = frameRate(minFrameDuration: minFrame, nominal: nominalRate)
            if let description = descriptions.first {
                info.codec = fourCC(CMFormatDescriptionGetMediaSubType(description))
                info.colour = colour(of: description)
            }
        }

        var channels = 0
        var rate: Double?
        for track in audioTracks {
            let descriptions = try await track.load(.formatDescriptions)
            for description in descriptions {
                if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                    channels += Int(basic.mChannelsPerFrame)
                    rate = rate ?? basic.mSampleRate
                }
            }
        }
        if channels > 0 {
            info.audioChannels = channels
            info.sampleRate = rate
        }
        return info
    }

    /// The length of a track's media, summed from its edits in the media's own
    /// timescale, or nil when it has none.
    static func mediaDuration(_ segments: [AVAssetTrackSegment]) -> Rational? {
        var total = Rational.zero
        for segment in segments where !segment.isEmpty {
            let d = segment.timeMapping.source.duration
            guard d.isNumeric, d.value > 0 else { return nil }
            total = total + Rational(d.value, Int64(d.timescale))
        }
        return total > .zero ? total : nil
    }

    /// The exact rate: from the shortest frame's length where that is a
    /// plain rate, else the nominal rate matched to the rates editors use, so
    /// 23.976 is stored as 24000/1001.
    static func frameRate(minFrameDuration: CMTime, nominal: Float) -> FrameRate? {
        let known: [FrameRate] = [.film, .fps24, .fps25, .ntsc30, .fps30, .fps50, .ntsc60, .fps60, FrameRate(48), FrameRate(120), FrameRate(240)]
        if minFrameDuration.isNumeric, minFrameDuration.value > 0 {
            let rate = FrameRate(Rational(Int64(minFrameDuration.timescale), minFrameDuration.value))
            if let match = known.first(where: { abs($0.perSecond.seconds - rate.perSecond.seconds) < 0.001 }) { return match }
            if nominal <= 0 { return rate }
        }
        guard nominal > 0 else { return nil }
        if let match = known.first(where: { abs($0.perSecond.seconds - Double(nominal)) < 0.01 }) { return match }
        return FrameRate(Rational(seconds: Double(nominal), denominator: 1000))
    }

    static func colour(of description: CMFormatDescription) -> ColourInfo {
        func ext(_ key: CFString) -> String? {
            CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
        }
        let depth = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_Depth) as? Int
        let subtype = fourCC(CMFormatDescriptionGetMediaSubType(description))
        return ColourInfo(
            primaries: ext(kCMFormatDescriptionExtension_ColorPrimaries).map(cleaned),
            transfer: ext(kCMFormatDescriptionExtension_TransferFunction).map(cleaned),
            matrix: ext(kCMFormatDescriptionExtension_YCbCrMatrix).map(cleaned),
            bitDepth: bitDepth(subtype: subtype, profileDepth: depth, description: description))
    }

    /// Core Video's names, without their prefixes: `ITU_R_2100_HLG`.
    static func cleaned(_ name: String) -> String {
        name.replacingOccurrences(of: "kCVImageBufferColorPrimaries_", with: "")
            .replacingOccurrences(of: "kCVImageBufferTransferFunction_", with: "")
            .replacingOccurrences(of: "kCVImageBufferYCbCrMatrix_", with: "")
    }

    /// 10 for the codecs and profiles that carry 10 bits (HEVC Main 10,
    /// ProRes), 8 for the rest, nil when unknown.
    static func bitDepth(subtype: String, profileDepth: Int?, description: CMFormatDescription) -> Int? {
        if ["apcn", "apch", "apcs", "apco", "ap4h", "ap4x"].contains(subtype) { return subtype.hasPrefix("ap4") ? 12 : 10 }
        if subtype == "hvc1" || subtype == "hev1" {
            // HEVC's decoder configuration names its bit depth; the
            // transfer is a good guide where it does not.
            if let atoms = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
               let hvcC = atoms["hvcC"] as? Data, hvcC.count > 17 {
                // Byte 17 of the HEVC configuration: bitDepthLumaMinus8.
                return Int(hvcC[hvcC.startIndex + 17] & 0x07) + 8
            }
        }
        if subtype == "avc1" { return 8 }
        return nil
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}
