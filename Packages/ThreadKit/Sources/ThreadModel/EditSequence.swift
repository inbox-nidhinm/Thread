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
    /// Notes left on the picture, in the order they were written.
    public var comments: [Comment] = []
    /// The format was chosen by hand, so the first clip placed leaves it.
    public var keepsFormat = false
    /// How long every sound clip takes to rise from silence at its start
    /// and fall to it at its end, so cuts do not click. Zero is none.
    public var softFade = Rational.zero

    public init(id: UUID = UUID(), name: String, format: SequenceFormat = SequenceFormat(), videoTracks: [Track]? = nil,
                audioTracks: [Track]? = nil, markers: [Marker] = []) {
        self.id = id
        self.name = name
        self.format = format
        self.videoTracks = videoTracks ?? [Track(name: "V1"), Track(name: "V2")]
        self.audioTracks = audioTracks ?? [Track(name: "A1"), Track(name: "A2")]
        self.markers = markers
    }

    private enum CodingKeys: String, CodingKey { case id, name, format, videoTracks, audioTracks, markers, comments, keepsFormat, softFade }

    /// Markers and what follows them came after the first files were written.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        format = try c.decode(SequenceFormat.self, forKey: .format)
        videoTracks = try c.decode([Track].self, forKey: .videoTracks)
        audioTracks = try c.decode([Track].self, forKey: .audioTracks)
        markers = try c.decodeIfPresent([Marker].self, forKey: .markers) ?? []
        comments = try c.decodeIfPresent([Comment].self, forKey: .comments) ?? []
        keepsFormat = try c.decodeIfPresent(Bool.self, forKey: .keepsFormat) ?? false
        softFade = try c.decodeIfPresent(Rational.self, forKey: .softFade) ?? .zero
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
/// file, at `start` in the sequence, `duration` long there. At a `speed`
/// other than 1 it shows `duration × speed` of the file (0 holds one frame:
/// a freeze frame), and reversed it runs from the end of that footage back
/// (`ClipFootage.swift`).
public struct Clip: Codable, Sendable, Equatable, Identifiable {
    /// Set anew only on a copy (`Duplicating.swift`).
    public internal(set) var id: UUID
    public var mediaID: UUID
    public var start: Rational
    public var sourceStart: Rational
    public var duration: Rational
    /// Clips that move and trim together, such as a video's picture and its
    /// sound on an audio track. Nil when the clip stands alone.
    public var linkID: UUID?
    /// The sound's level as a share of the file's: 1 (100%) as the file
    /// has it, 0 silent, up to `Clip.loudest` (200%). Only sound uses it.
    /// A plain percentage, not decibels: Thread is meant to be simple (the
    /// user, 22 December 2026).
    public var volume: Double = 1
    /// How fast the footage plays: 1 as shot, 1/2 half speed, 2 double; 0
    /// is a freeze frame.
    public var speed: Rational = Rational(1)
    /// The length last typed for the clip, which set its speed. Nil once a
    /// speed is chosen instead; a trim leaves it behind (`hasTypedDuration`).
    public var typedDuration: Rational?
    public var isReversed = false
    /// Where and how the picture sits in the frame. Only pictures use it.
    public var transform = ClipTransform()
    /// The transition at the clip's start: from the clip touching it, or
    /// from nothing when none does.
    public var transitionIn: Transition?
    /// The transition at its end, into nothing: only where no clip touches
    /// its end (a cut's transition belongs to the clip after it).
    public var transitionOut: Transition?
    /// The words, for a text clip. It has no file, and its `mediaID` is an
    /// id no media has.
    public var text: ClipText?

    public static let loudest = 2.0

    public init(id: UUID = UUID(), mediaID: UUID, start: Rational, sourceStart: Rational = .zero, duration: Rational, linkID: UUID? = nil,
                volume: Double = 1, speed: Rational = Rational(1), isReversed: Bool = false, transform: ClipTransform = ClipTransform(),
                transitionIn: Transition? = nil, transitionOut: Transition? = nil) {
        self.id = id
        self.mediaID = mediaID
        self.start = start
        self.sourceStart = sourceStart
        self.duration = duration
        self.linkID = linkID
        self.volume = volume
        self.speed = speed
        self.isReversed = isReversed
        self.transform = transform
        self.transitionIn = transitionIn
        self.transitionOut = transitionOut
    }

    /// A text clip, which has words in place of a file.
    public init(text: ClipText, start: Rational, duration: Rational, transform: ClipTransform = ClipTransform()) {
        self.init(mediaID: UUID(), start: start, duration: duration, transform: transform)
        self.text = text
    }

    public var end: Rational { start + duration }

    private enum CodingKeys: String, CodingKey {
        case id, mediaID, start, sourceStart, duration, linkID, volume = "level", speed, typedDuration, isReversed = "reversed",
             transform, transitionIn, transitionOut, text
    }

    // Volume, speed, reversing, the transform and transitions are written only when set,
    // and read as unset from files made before they existed.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        mediaID = try c.decode(UUID.self, forKey: .mediaID)
        start = try c.decode(Rational.self, forKey: .start)
        sourceStart = try c.decode(Rational.self, forKey: .sourceStart)
        duration = try c.decode(Rational.self, forKey: .duration)
        linkID = try c.decodeIfPresent(UUID.self, forKey: .linkID)
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        speed = try c.decodeIfPresent(Rational.self, forKey: .speed) ?? Rational(1)
        typedDuration = try c.decodeIfPresent(Rational.self, forKey: .typedDuration)
        isReversed = try c.decodeIfPresent(Bool.self, forKey: .isReversed) ?? false
        transform = try c.decodeIfPresent(ClipTransform.self, forKey: .transform) ?? ClipTransform()
        transitionIn = try c.decodeIfPresent(Transition.self, forKey: .transitionIn)
        transitionOut = try c.decodeIfPresent(Transition.self, forKey: .transitionOut)
        text = try c.decodeIfPresent(ClipText.self, forKey: .text)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(mediaID, forKey: .mediaID)
        try c.encode(start, forKey: .start)
        try c.encode(sourceStart, forKey: .sourceStart)
        try c.encode(duration, forKey: .duration)
        try c.encodeIfPresent(linkID, forKey: .linkID)
        if volume != 1 { try c.encode(volume, forKey: .volume) }
        if speed != Rational(1) { try c.encode(speed, forKey: .speed) }
        try c.encodeIfPresent(typedDuration, forKey: .typedDuration)
        if isReversed { try c.encode(true, forKey: .isReversed) }
        if !transform.isIdentity { try c.encode(transform, forKey: .transform) }
        try c.encodeIfPresent(transitionIn, forKey: .transitionIn)
        try c.encodeIfPresent(transitionOut, forKey: .transitionOut)
        try c.encodeIfPresent(text, forKey: .text)
    }
}
