import Foundation

/// The words of a text clip and how they are set (the user, 23 December
/// 2026). A text clip has no file: it is this, drawn afresh at every size.
/// One line for each line typed, the box as large as the words; where it
/// sits in the frame is the clip's transform, 100% being its own size.
public struct ClipText: Codable, Sendable, Hashable {
    public enum Alignment: String, Codable, Sendable, CaseIterable {
        case left, center, right
    }

    public var words: String
    public var fontFamily: String
    /// 100 to 900, the CSS scale. The family's nearest face is used.
    public var fontWeight: Int
    /// In the sequence's pixels.
    public var fontSize: Double
    public var alignment: Alignment
    /// `#RRGGBB`, or `#RRGGBBAA` when it is see-through.
    public var colour: String

    public static let fontSizes = 1.0...2000.0

    public init(words: String, fontFamily: String = "SF Pro", fontWeight: Int = 400, fontSize: Double, alignment: Alignment = .left,
                colour: String = "#FFFFFF") {
        self.words = words
        self.fontFamily = fontFamily
        self.fontWeight = fontWeight
        self.fontSize = fontSize
        self.alignment = alignment
        self.colour = colour
    }

    /// The size a new text has: 72 in a 1080p sequence, and as large to the
    /// eye in any other.
    public static func newSize(in format: SequenceFormat) -> Double {
        max((Double(min(format.width, format.height)) / 15).rounded(), 1)
    }

    /// What the clip is called: the first line with something on it.
    public var name: String {
        let line = words.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return line.map { String($0.prefix(60)) } ?? "Text"
    }

    /// Red, green, blue and opacity, 0 to 1; white for what is not a colour.
    public var rgba: (r: Double, g: Double, b: Double, a: Double) {
        let hex = colour.hasPrefix("#") ? String(colour.dropFirst()) : colour
        guard hex.count == 6 || hex.count == 8, let read = UInt32(hex, radix: 16) else { return (1, 1, 1, 1) }
        let v = hex.count == 8 ? read : read << 8 | 0xFF
        func part(_ shift: UInt32) -> Double { Double(v >> shift & 0xFF) / 255 }
        return (part(24), part(16), part(8), part(0))
    }
}

extension ClipTransform {
    public init(x: Double, y: Double) {
        self.init()
        self.x = x
        self.y = y
    }

    /// The place that keeps a text where it reads from as its box goes from
    /// one size to another: the top stays, and the left side, the middle or
    /// the right, as it is aligned. A transform places the box's middle, so
    /// without this a line would creep left as it is typed.
    public func holding(_ alignment: ClipText.Alignment, from old: (width: Double, height: Double),
                        to new: (width: Double, height: Double)) -> ClipTransform {
        let across: Double = switch alignment {
        case .left: 0.5
        case .center: 0
        case .right: -0.5
        }
        let dx = (new.width - old.width) * across * scale * (isFlippedHorizontally ? -1 : 1)
        let dy = (new.height - old.height) / 2 * scale * (isFlippedVertically ? -1 : 1)
        let turn = rotation * .pi / 180
        var moved = self
        moved.x += dx * cos(turn) - dy * sin(turn)
        moved.y += dx * sin(turn) + dy * cos(turn)
        return moved
    }
}

extension EditSequence {
    /// The track a new text goes on: over everything showing in that
    /// stretch, and never lower than V2, which leaves V1 for footage.
    public func textTrack(from start: Rational, to end: Rational) -> Int {
        let under = videoTracks.lastIndex { $0.clips.contains { $0.start < end && start < $0.end } } ?? 0
        return graphicsTrack(above: under, from: start, to: end)
    }

    /// The first video placed gives the sequence its size and rate: text put
    /// there before it stays as large to the eye and where it was.
    public mutating func refitTexts(to new: SequenceFormat) {
        let by = Double(min(new.width, new.height)) / Double(max(min(format.width, format.height), 1))
        let frame = new.frameRate.frameDuration
        updateClips(Set(allClips.filter { $0.text != nil }.map(\.id))) { clip in
            clip.text?.fontSize *= by
            clip.transform.x *= by
            clip.transform.y *= by
            let end = clip.end.rounded(to: new.frameRate)
            clip.start = clip.start.rounded(to: new.frameRate)
            clip.duration = max(end - clip.start, frame)
        }
    }

    /// Whether the first video placed sets the format: nothing is there yet
    /// but text.
    public var awaitsFootage: Bool { !keepsFormat && allClips.allSatisfy { $0.text != nil } }
}
