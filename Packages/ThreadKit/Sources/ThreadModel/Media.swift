import Foundation

/// What a media file holds, which decides the folder a copy goes into and
/// what it can do on the timeline.
public enum MediaKind: String, Codable, Sendable, CaseIterable {
    case video, audio, image
    /// A Twine project, drawn live by Twine's own renderer and see-through
    /// where it draws nothing. It is always linked, never copied: a copy
    /// would no longer follow the project in Twine.
    case twine

    /// The folder a copy of this kind goes into, inside the project folder's
    /// `Media` folder.
    public var folderName: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Images"
        case .twine: "Twine"
        }
    }
}

/// One file the project uses: a video, a sound or a picture.
public struct MediaAsset: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var kind: MediaKind
    /// The file's name as it was when imported, extension included, for the
    /// media list.
    public var name: String
    /// Where the file is now.
    public var storage: MediaStorage
    /// Where it was found when it was imported, kept after a copy is made so
    /// the original can be found again.
    public var originalPath: String
    public var fingerprint: MediaFingerprint
    public var info: MediaInfo

    public init(id: UUID = UUID(), kind: MediaKind, name: String, storage: MediaStorage, originalPath: String, fingerprint: MediaFingerprint, info: MediaInfo) {
        self.id = id
        self.kind = kind
        self.name = name
        self.storage = storage
        self.originalPath = originalPath
        self.fingerprint = fingerprint
        self.info = info
    }
}

/// Where a media file lives.
public enum MediaStorage: Codable, Sendable, Hashable {
    /// Left where it was in the Finder.
    case linked(LinkedFile)
    /// Copied into the project folder. The path is relative to the folder the
    /// `.thread` file sits in, such as `Media/Video/Beach.mov`, so the whole
    /// folder can be moved or renamed.
    case copied(relativePath: String)

    public var isCopied: Bool {
        if case .copied = self { return true }
        return false
    }
}

/// A file left where it was: its last known path, and a bookmark, macOS's own
/// way of finding a file again after it has been moved or renamed on the
/// same disk.
public struct LinkedFile: Codable, Sendable, Hashable {
    public var path: String
    public var bookmark: Data?

    public init(path: String, bookmark: Data? = nil) {
        self.path = path
        self.bookmark = bookmark
    }
}

/// Enough to tell whether two files are the same without reading all of a
/// file that may be many gigabytes: its size and a SHA-256 of its first and
/// last megabyte.
public struct MediaFingerprint: Codable, Sendable, Hashable {
    public var byteCount: Int64
    public var sampleHash: String

    public init(byteCount: Int64, sampleHash: String) {
        self.byteCount = byteCount
        self.sampleHash = sampleHash
    }
}

/// The facts read from a file when it is imported.
public struct MediaInfo: Codable, Sendable, Equatable {
    /// Nil for a picture, which lasts as long as its clip.
    public var duration: Rational?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var frameRate: FrameRate?
    /// The video codec's four letters as the file names it (`avc1`, `hvc1`,
    /// `apcn` for ProRes 422), or nil.
    public var codec: String?
    public var colour: ColourInfo?
    public var audioChannels: Int?
    public var sampleRate: Double?

    public init(duration: Rational? = nil, pixelWidth: Int? = nil, pixelHeight: Int? = nil, frameRate: FrameRate? = nil, codec: String? = nil, colour: ColourInfo? = nil, audioChannels: Int? = nil, sampleRate: Double? = nil) {
        self.duration = duration
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameRate = frameRate
        self.codec = codec
        self.colour = colour
        self.audioChannels = audioChannels
        self.sampleRate = sampleRate
    }

    public var hasSound: Bool { (audioChannels ?? 0) > 0 }
}

/// How a picture's colours are tagged, as the file says.
public struct ColourInfo: Codable, Sendable, Equatable {
    /// Which colours red, green and blue are: `ITU_R_709_2`, `ITU_R_2020`,
    /// `P3_D65`, as Core Video names them, or nil when untagged.
    public var primaries: String?
    /// How brightness is coded: `ITU_R_709_2`, `ITU_R_2100_HLG`,
    /// `SMPTE_ST_2084_PQ`, `sRGB`, or nil when untagged.
    public var transfer: String?
    /// How colour is turned into luma and chroma: `ITU_R_709_2`, `ITU_R_2020`.
    public var matrix: String?
    /// Bits per channel, 8 or 10 for most video.
    public var bitDepth: Int?

    public init(primaries: String? = nil, transfer: String? = nil, matrix: String? = nil, bitDepth: Int? = nil) {
        self.primaries = primaries
        self.transfer = transfer
        self.matrix = matrix
        self.bitDepth = bitDepth
    }

    public var dynamicRange: DynamicRange {
        switch transfer {
        case "ITU_R_2100_HLG": .hlg
        case "SMPTE_ST_2084_PQ": .pq
        default: .sdr
        }
    }
}

/// Standard or high dynamic range, and which of the two HDR codings.
public enum DynamicRange: String, Codable, Sendable, CaseIterable {
    case sdr, hlg, pq

    public var isHDR: Bool { self != .sdr }

    /// As shown in the media list and settings.
    public var label: String {
        switch self {
        case .sdr: "SDR"
        case .hlg: "HDR HLG"
        case .pq: "HDR PQ"
        }
    }
}
