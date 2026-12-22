import Foundation

/// How a picture clip sits in the frame: moved, sized, turned, see-through,
/// mirrored and cropped. Unset, the clip is fitted inside the frame and
/// centred, as every clip was before this existed.
public struct ClipTransform: Codable, Sendable, Equatable {
    /// How far the clip's middle is from the frame's, in the sequence's
    /// pixels: right and down are positive.
    public var x = 0.0
    public var y = 0.0
    /// 1 (100%) is the clip fitted inside the frame.
    public var scale = 1.0
    /// Degrees, clockwise, about the clip's middle.
    public var rotation = 0.0
    /// 0 is clear, 1 solid.
    public var opacity = 1.0
    public private(set) var isFlippedHorizontally = false
    public private(set) var isFlippedVertically = false
    /// How much of the picture is cut away from each side, as a share of
    /// its width or height. The sides are those seen in the frame before it
    /// is turned, mirrored or not.
    public var cropLeft = 0.0
    public var cropTop = 0.0
    public var cropRight = 0.0
    public var cropBottom = 0.0

    public static let scales = 0.01...10.0

    public init() {}

    public var isIdentity: Bool { self == ClipTransform() }

    /// Mirrors the clip left to right. The crop goes with the picture, so
    /// what was cut away stays cut away.
    public mutating func setFlippedHorizontally(_ on: Bool) {
        guard on != isFlippedHorizontally else { return }
        isFlippedHorizontally = on
        swap(&cropLeft, &cropRight)
    }

    /// Mirrors the clip top to bottom, its crop too.
    public mutating func setFlippedVertically(_ on: Bool) {
        guard on != isFlippedVertically else { return }
        isFlippedVertically = on
        swap(&cropTop, &cropBottom)
    }

    /// The same, with every number one that can be drawn: opposite crops
    /// never pass each other, the second giving way.
    public var held: ClipTransform {
        func finite(_ v: Double, _ other: Double) -> Double { v.isFinite ? v : other }
        func share(_ v: Double) -> Double { min(max(finite(v, 0), 0), 1) }
        var t = self
        t.x = finite(x, 0)
        t.y = finite(y, 0)
        t.scale = min(max(finite(scale, 1), Self.scales.lowerBound), Self.scales.upperBound)
        t.rotation = finite(rotation, 0)
        t.opacity = share(finite(opacity, 1))
        t.cropLeft = share(cropLeft)
        t.cropTop = share(cropTop)
        t.cropRight = min(share(cropRight), 1 - t.cropLeft)
        t.cropBottom = min(share(cropBottom), 1 - t.cropTop)
        return t
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, scale, rotation, opacity, isFlippedHorizontally = "flipH", isFlippedVertically = "flipV",
             cropLeft, cropTop, cropRight, cropBottom
    }

    // Only what is set is written, and what is not there reads as unset.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys, _ unset: Double) throws -> Double { try c.decodeIfPresent(Double.self, forKey: key) ?? unset }
        x = try number(.x, 0)
        y = try number(.y, 0)
        scale = try number(.scale, 1)
        rotation = try number(.rotation, 0)
        opacity = try number(.opacity, 1)
        isFlippedHorizontally = try c.decodeIfPresent(Bool.self, forKey: .isFlippedHorizontally) ?? false
        isFlippedVertically = try c.decodeIfPresent(Bool.self, forKey: .isFlippedVertically) ?? false
        cropLeft = try number(.cropLeft, 0)
        cropTop = try number(.cropTop, 0)
        cropRight = try number(.cropRight, 0)
        cropBottom = try number(.cropBottom, 0)
        self = held
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func write(_ v: Double, _ key: CodingKeys, unless unset: Double) throws { if v != unset { try c.encode(v, forKey: key) } }
        try write(x, .x, unless: 0)
        try write(y, .y, unless: 0)
        try write(scale, .scale, unless: 1)
        try write(rotation, .rotation, unless: 0)
        try write(opacity, .opacity, unless: 1)
        if isFlippedHorizontally { try c.encode(true, forKey: .isFlippedHorizontally) }
        if isFlippedVertically { try c.encode(true, forKey: .isFlippedVertically) }
        try write(cropLeft, .cropLeft, unless: 0)
        try write(cropTop, .cropTop, unless: 0)
        try write(cropRight, .cropRight, unless: 0)
        try write(cropBottom, .cropBottom, unless: 0)
    }
}
