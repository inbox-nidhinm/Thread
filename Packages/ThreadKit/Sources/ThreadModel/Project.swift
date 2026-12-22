import Foundation

/// A whole Thread project: its settings, the media it uses and its
/// sequences. Plain values, so undo can keep a copy of the whole thing.
public struct Project: Codable, Sendable, Equatable {
    public var settings: ProjectSettings
    public var media: [MediaAsset]
    public var sequences: [EditSequence]
    /// The moment the project's picture on the home screen shows, when one
    /// is chosen; nil is the first frame with a picture.
    public var thumbnailTime: Rational?

    public init(settings: ProjectSettings = ProjectSettings(), media: [MediaAsset] = [], sequences: [EditSequence] = [EditSequence(name: "Sequence 1")],
                thumbnailTime: Rational? = nil) {
        self.settings = settings
        self.media = media
        self.sequences = sequences
        self.thumbnailTime = thumbnailTime
    }

    /// The first moment a clip shows, as many sequences start later than
    /// zero; nil with no picture on the timeline.
    public var firstPictureTime: Rational? {
        sequences.first?.videoTracks.filter { !$0.isHidden }.flatMap(\.clips).map(\.start).min()
    }

    /// The moment the home screen's picture shows: the one chosen, held to
    /// the last frame should the sequence be shorter since, or the first.
    public var thumbnailMoment: Rational? {
        guard let first = firstPictureTime, let sequence = sequences.first else { return nil }
        guard let thumbnailTime else { return first }
        return max(min(thumbnailTime, sequence.duration - sequence.format.frameRate.frameDuration), .zero)
    }

    public func asset(_ id: UUID) -> MediaAsset? { media.first { $0.id == id } }

    /// The media already in the project with this fingerprint, if any: the
    /// same file imported again.
    public func asset(matching fingerprint: MediaFingerprint) -> MediaAsset? {
        media.first { $0.fingerprint == fingerprint }
    }
}

public struct ProjectSettings: Codable, Sendable, Equatable {
    public var mediaFiles: MediaFilesMode
    /// Where copied media go: `Media` in the project's folder, or a folder
    /// chosen for them.
    public var mediaLocation: FileLocation
    /// How often the viewer shows a new picture while playing; nil is every
    /// frame of the sequence. Speed and sound stay as they are.
    public var playbackRate: FrameRate?
    public var proxySize: ProxySize
    public var proxyLocation: FileLocation
    /// Where the pictures and waveforms drawn from the media are kept.
    public var cacheLocation: FileLocation

    public init(mediaFiles: MediaFilesMode = .leaveInPlace, mediaLocation: FileLocation = .project, playbackRate: FrameRate? = nil,
                proxySize: ProxySize = .p720, proxyLocation: FileLocation = .standard, cacheLocation: FileLocation = .standard) {
        self.mediaFiles = mediaFiles
        self.mediaLocation = mediaLocation
        self.playbackRate = playbackRate
        self.proxySize = proxySize
        self.proxyLocation = proxyLocation
        self.cacheLocation = cacheLocation
    }

    private enum CodingKeys: String, CodingKey {
        case mediaFiles, mediaLocation, playbackRate, proxySize, proxyLocation, cacheLocation
    }

    /// All but the first came after the first files were written.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mediaFiles = try c.decode(MediaFilesMode.self, forKey: .mediaFiles)
        mediaLocation = try c.decodeIfPresent(FileLocation.self, forKey: .mediaLocation) ?? .project
        playbackRate = try c.decodeIfPresent(FrameRate.self, forKey: .playbackRate)
        proxySize = try c.decodeIfPresent(ProxySize.self, forKey: .proxySize) ?? .p720
        proxyLocation = try c.decodeIfPresent(FileLocation.self, forKey: .proxyLocation) ?? .standard
        cacheLocation = try c.decodeIfPresent(FileLocation.self, forKey: .cacheLocation) ?? .standard
    }
}

/// Where a kind of file the project makes is kept.
public enum FileLocation: Codable, Sendable, Hashable {
    /// In Thread's own folder on this Mac, shared by every project.
    case standard
    /// In the project's folder, so it goes wherever the project goes.
    case project
    /// In a folder chosen for it.
    case folder(LinkedFile)
}

/// How large proxies are: the pixels on their long side at most.
public enum ProxySize: Int, Codable, Sendable, CaseIterable {
    case p540 = 960, p720 = 1280, p1080 = 1920

    public var longSide: Int { rawValue }

    public var label: String {
        switch self {
        case .p540: "540p"
        case .p720: "720p"
        case .p1080: "1080p"
        }
    }
}

/// Whether imported files stay where they are or are copied into the
/// project folder, sorted by kind.
public enum MediaFilesMode: String, Codable, Sendable, CaseIterable {
    case leaveInPlace
    case copyIntoProject
}
