import Foundation

/// A sequence (named so to stay clear of Swift's own `Sequence`): tracks of
/// clips at one size, frame rate and colour. Clips sit anywhere on any track
/// (free tracks, the user's choice), and never overlap on one track.
/// Video tracks are listed bottom first (V1 is under V2), as are audio
/// tracks from the top (A1 nearest the video).
public struct EditSequence: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var format: SequenceFormat
    public var videoTracks: [Track]
    public var audioTracks: [Track]
    /// Points in time named on the ruler, in time order.
    public var markers: [Marker]

    public init(id: UUID = UUID(), name: String, format: SequenceFormat = SequenceFormat(), videoTracks: [Track]? = nil,
                audioTracks: [Track]? = nil, markers: [Marker] = []) {
        self.id = id
        self.name = name
        self.format = format
        self.videoTracks = videoTracks ?? [Track(name: "V1"), Track(name: "V2")]
        self.audioTracks = audioTracks ?? [Track(name: "A1"), Track(name: "A2")]
        self.markers = markers
    }

    private enum CodingKeys: String, CodingKey { case id, name, format, videoTracks, audioTracks, markers }

    /// Markers came after the first files were written.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        format = try c.decode(SequenceFormat.self, forKey: .format)
        videoTracks = try c.decode([Track].self, forKey: .videoTracks)
        audioTracks = try c.decode([Track].self, forKey: .audioTracks)
        markers = try c.decodeIfPresent([Marker].self, forKey: .markers) ?? []
    }
}

/// A named point in the sequence, shown on the ruler. It stays at its time
/// whatever the clips do.
public struct Marker: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var time: Rational
    /// Empty until named.
    public var name: String

    public init(id: UUID = UUID(), time: Rational, name: String = "") {
        self.id = id
        self.time = time
        self.name = name
    }
}

/// A sequence's picture: size, frame rate and the colour it is made in.
public struct SequenceFormat: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var frameRate: FrameRate
    public var dynamicRange: DynamicRange

    public init(width: Int = 3840, height: Int = 2160, frameRate: FrameRate = .fps25, dynamicRange: DynamicRange = .sdr) {
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.dynamicRange = dynamicRange
    }
}

/// A row of clips, in time order. Video tracks are drawn bottom first (V2
/// over V1); audio tracks are all heard.
public struct Track: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    /// An audio track that is not heard.
    public var isMuted: Bool
    /// A track nothing can change.
    public var isLocked: Bool
    /// A video track that is not seen.
    public var isHidden: Bool
    /// An audio track heard on its own, with the other unsoloed ones silent.
    public var isSolo: Bool
    /// Drawn as a thin strip of names, without pictures or waveforms.
    public var isCollapsed: Bool
    public var clips: [Clip]

    public init(id: UUID = UUID(), name: String, isMuted: Bool = false, isLocked: Bool = false,
                isHidden: Bool = false, isSolo: Bool = false, isCollapsed: Bool = false, clips: [Clip] = []) {
        self.id = id
        self.name = name
        self.isMuted = isMuted
        self.isLocked = isLocked
        self.isHidden = isHidden
        self.isSolo = isSolo
        self.isCollapsed = isCollapsed
        self.clips = clips
    }

    private enum CodingKeys: String, CodingKey { case id, name, isMuted, isLocked, isHidden, isSolo, isCollapsed, clips }

    /// Hidden, solo and collapsed came after the first files were written.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        isLocked = try c.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
        isHidden = try c.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        isSolo = try c.decodeIfPresent(Bool.self, forKey: .isSolo) ?? false
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
        clips = try c.decode([Clip].self, forKey: .clips)
    }
}

/// A piece of one media file placed on a track: from `sourceStart` in the
/// file, `duration` long, at `start` in the sequence.
public struct Clip: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var mediaID: UUID
    public var start: Rational
    public var sourceStart: Rational
    public var duration: Rational
    /// Clips that move and trim together, such as a video's picture and its
    /// sound on an audio track. Nil when the clip stands alone.
    public var linkID: UUID?
    /// The sound's level in decibels, 0 as the file has it, from
    /// `Clip.silent` (heard as nothing) to `Clip.loudest`. Only sound uses it.
    public var volume: Double = 0
    /// Where the sound sits between the speakers, from -1 (left) through 0
    /// (centre) to 1 (right).
    public var pan: Double = 0

    public static let silent = -60.0
    public static let loudest = 12.0

    public init(id: UUID = UUID(), mediaID: UUID, start: Rational, sourceStart: Rational = .zero, duration: Rational, linkID: UUID? = nil,
                volume: Double = 0, pan: Double = 0) {
        self.id = id
        self.mediaID = mediaID
        self.start = start
        self.sourceStart = sourceStart
        self.duration = duration
        self.linkID = linkID
        self.volume = volume
        self.pan = pan
    }

    public var end: Rational { start + duration }

    /// The level as a factor of the file's: 1 at 0 dB, 0 at `silent`.
    public var gain: Double { volume <= Self.silent ? 0 : pow(10, volume / 20) }

    private enum CodingKeys: String, CodingKey { case id, mediaID, start, sourceStart, duration, linkID, volume, pan }

    // Volume and pan are written only when changed, and read as 0 from files
    // made before they existed.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        mediaID = try c.decode(UUID.self, forKey: .mediaID)
        start = try c.decode(Rational.self, forKey: .start)
        sourceStart = try c.decode(Rational.self, forKey: .sourceStart)
        duration = try c.decode(Rational.self, forKey: .duration)
        linkID = try c.decodeIfPresent(UUID.self, forKey: .linkID)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0
        pan = try c.decodeIfPresent(Double.self, forKey: .pan) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(mediaID, forKey: .mediaID)
        try c.encode(start, forKey: .start)
        try c.encode(sourceStart, forKey: .sourceStart)
        try c.encode(duration, forKey: .duration)
        try c.encodeIfPresent(linkID, forKey: .linkID)
        if volume != 0 { try c.encode(volume, forKey: .volume) }
        if pan != 0 { try c.encode(pan, forKey: .pan) }
    }
}
