import AVFoundation
import Foundation
import ThreadModel

/// What an export makes. Kept to a few plain choices: Thread is meant to be
/// simple (the user, 22 December 2026).
public struct ExportSettings: Sendable, Equatable {
    /// H.264 in MP4, small and played anywhere, always SDR (an HDR sequence
    /// is brought down to SDR). HEVC in MP4, smaller for its quality,
    /// keeping HDR. ProRes 422 HQ in MOV, large, for other editing apps,
    /// keeping HDR. The names are Twine's Format menu's.
    public enum Kind: String, Sendable, CaseIterable {
        case h264, hevc, proRes

        public var title: String {
            switch self {
            case .h264: "H.264"
            case .hevc: "HEVC"
            case .proRes: "ProRes 422 HQ"
            }
        }

        public var fileType: AVFileType { self == .proRes ? .mov : .mp4 }
        public var fileExtension: String { self == .proRes ? "mov" : "mp4" }
        public var keepsHDR: Bool { self != .h264 }
    }

    /// The sequence's own size, or brought down to 1080 or 720 lines high
    /// (never up).
    public enum Size: String, Sendable, CaseIterable {
        case full, hd1080, hd720

        public var title: String {
            switch self {
            case .full: "Full"
            case .hd1080: "1080p"
            case .hd720: "720p"
            }
        }

        var lines: Int? {
            switch self {
            case .full: nil
            case .hd1080: 1080
            case .hd720: 720
            }
        }
    }

    public var kind: Kind
    public var size: Size
    /// The stretch of the sequence written, from its start to its end.
    public var range: Range<Rational>
    public var sound: Bool

    public init(kind: Kind = .h264, size: Size = .full, range: Range<Rational>, sound: Bool = true) {
        self.kind = kind
        self.size = size
        self.range = range
        self.sound = sound
    }

    /// The picture's size in the file: the sequence's, scaled to the lines
    /// asked for when it has more, even on both sides.
    public func pixels(for format: SequenceFormat) -> (width: Int, height: Int) {
        guard let lines = size.lines, format.height > lines else { return (format.width, format.height) }
        let scale = Double(lines) / Double(format.height)
        return (Int((Double(format.width) * scale / 2).rounded()) * 2, lines)
    }

    /// SDR, HLG or PQ in the file: the sequence's, unless the kind is SDR
    /// only.
    public func dynamicRange(for format: SequenceFormat) -> DynamicRange {
        kind.keepsHDR ? format.dynamicRange : .sdr
    }
}
