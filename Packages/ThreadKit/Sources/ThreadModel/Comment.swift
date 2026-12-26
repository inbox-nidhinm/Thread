import Foundation

/// A note left on the picture at one moment, or over a stretch of the
/// timeline (`duration`), as Twine's comments (the user,
/// 23 December 2026): a pin at a place, and with it, when the comment was
/// drawn rather than clicked, a brush line starting at the pin. Comments are
/// for the people making the edit: they are never drawn into an export or
/// the project's picture on Home.
///
/// Twine's can also sit in a frame and follow it. Thread has no frames, so
/// every comment sits on the sequence's picture.
public struct Comment: Codable, Sendable, Equatable, Identifiable {
    /// A place on the picture as shares of its width and height, 0 to 1 from
    /// the top-left, so a comment keeps its spot when the sequence's
    /// resolution changes (the first clip placed changes it by itself). A
    /// line may run past the picture's edges.
    public struct Point: Codable, Sendable, Equatable {
        public var x: Double
        public var y: Double

        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }

        public var isFinite: Bool { x.isFinite && y.isFinite }
    }

    public let id: UUID
    public var text: String
    /// The moment it was left at, on a frame's start. It shows only while
    /// the viewer is on this frame, or on one of those `duration` covers.
    public var time: Rational
    /// How long it is about, from `time`, when it was dragged out along the
    /// ruler. Zero for a comment on one frame.
    public var duration: Rational
    /// When it was written, for the "2 mins ago" on its card and in the list.
    public var created: Date
    /// Where the pin sits.
    public var point: Point
    /// The brush line drawn with it. `point` is its first point: the pin
    /// sits where the line began. Empty for a comment made with a click.
    public var stroke: [Point]
    /// Resolved comments leave the viewer and the ruler, and show greyed in
    /// the list.
    public var isResolved: Bool

    public init(id: UUID = UUID(), text: String, time: Rational, duration: Rational = .zero, created: Date = Date(), point: Point, stroke: [Point] = [],
                isResolved: Bool = false) {
        self.id = id
        self.text = text
        self.time = time
        self.duration = duration
        self.created = created
        self.point = point
        self.stroke = stroke
        self.isResolved = isResolved
    }

    private enum CodingKeys: String, CodingKey { case id, text, time, duration, created, point, stroke, isResolved = "resolved" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        time = max(try c.decode(Rational.self, forKey: .time), .zero)
        duration = max(try c.decodeIfPresent(Rational.self, forKey: .duration) ?? .zero, .zero)
        created = try c.decode(Date.self, forKey: .created)
        point = try c.decode(Point.self, forKey: .point)
        stroke = try c.decodeIfPresent([Point].self, forKey: .stroke) ?? []
        isResolved = try c.decodeIfPresent(Bool.self, forKey: .isResolved) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(text, forKey: .text)
        try c.encode(time, forKey: .time)
        if hasLength { try c.encode(duration, forKey: .duration) }
        try c.encode(created, forKey: .created)
        try c.encode(point, forKey: .point)
        if !stroke.isEmpty { try c.encode(stroke, forKey: .stroke) }
        if isResolved { try c.encode(true, forKey: .isResolved) }
    }

    /// Whether it is about a stretch of time rather than one frame.
    public var hasLength: Bool { duration > .zero }
    /// Where its stretch ends: the start of the first frame after it. Its
    /// own moment when it has none.
    public var end: Rational { time + duration }

    /// Whether the frame a time falls on is its frame, or in its stretch.
    public func isAt(_ time: Rational, rate: FrameRate) -> Bool {
        let frame = time.floored(to: rate), first = self.time.floored(to: rate)
        return frame == first || (frame > first && frame < end)
    }

    fileprivate var isValid: Bool { time >= .zero && duration >= .zero && point.isFinite && stroke.allSatisfy(\.isFinite) }
}

extension EditSequence {
    /// Every comment, newest first, as the list shows them.
    public var commentsNewestFirst: [Comment] { comments.sorted { $0.created > $1.created } }

    /// Adds a comment; one already there, or nowhere, is left out.
    public mutating func addComment(_ comment: Comment) {
        guard comment.isValid, !comments.contains(where: { $0.id == comment.id }) else { return }
        comments.append(comment)
    }

    /// Replaces comments with edited copies, matched by id.
    public mutating func updateComments(_ edited: [Comment]) {
        for comment in edited where comment.isValid {
            if let i = comments.firstIndex(where: { $0.id == comment.id }) { comments[i] = comment }
        }
    }

    public mutating func removeComments(_ ids: Set<UUID>) {
        comments.removeAll { ids.contains($0.id) }
    }
}
