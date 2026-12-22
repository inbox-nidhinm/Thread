import Foundation

/// A sequence (named so to stay clear of Swift's own `Sequence`): tracks of clips at one size, frame rate and colour. Clips sit
/// anywhere on any track (free tracks, the user's choice); the timeline that
/// edits them comes in milestone 3, but the shape is set now so files made
/// from the first version open in every later one.
public struct EditSequence: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var format: SequenceFormat
    public var videoTracks: [Track]
    public var audioTracks: [Track]

    public init(id: UUID = UUID(), name: String, format: SequenceFormat = SequenceFormat(), videoTracks: [Track]? = nil, audioTracks: [Track]? = nil) {
        self.id = id
        self.name = name
        self.format = format
        self.videoTracks = videoTracks ?? [Track(name: "V1")]
        self.audioTracks = audioTracks ?? [Track(name: "A1"), Track(name: "A2")]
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

/// A row of clips. Video tracks are drawn bottom first (V2 over V1); audio
/// tracks are all heard.
public struct Track: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var isMuted: Bool
    public var isLocked: Bool
    public var clips: [Clip]

    public init(id: UUID = UUID(), name: String, isMuted: Bool = false, isLocked: Bool = false, clips: [Clip] = []) {
        self.id = id
        self.name = name
        self.isMuted = isMuted
        self.isLocked = isLocked
        self.clips = clips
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

    public init(id: UUID = UUID(), mediaID: UUID, start: Rational, sourceStart: Rational = .zero, duration: Rational, linkID: UUID? = nil) {
        self.id = id
        self.mediaID = mediaID
        self.start = start
        self.sourceStart = sourceStart
        self.duration = duration
        self.linkID = linkID
    }

    public var end: Rational { start + duration }
}
