import Foundation

/// An exact fraction, for times and frame rates. Video counts time in
/// fractions (a frame at 23.976 fps lasts exactly 1001/24000 of a second), and
/// a cut must land on the same frame however many times it is moved, so no
/// time in a project is ever a `Double`.
///
/// Always kept in lowest terms with a positive denominator, so two equal
/// values are equal field by field and encode to the same bytes.
public struct Rational: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let numerator: Int64
    public let denominator: Int64

    public init(_ numerator: Int64, _ denominator: Int64 = 1) {
        precondition(denominator != 0, "A fraction cannot have 0 below the line")
        let sign: Int64 = denominator < 0 ? -1 : 1
        let d = Self.gcd(Swift.abs(numerator), Swift.abs(denominator))
        self.numerator = sign * numerator / max(d, 1)
        self.denominator = sign * denominator / max(d, 1)
    }

    public static let zero = Rational(0)

    /// The nearest fraction to a decimal with the given denominator.
    public init(seconds: Double, denominator: Int64 = 600) {
        self.init(Int64((seconds * Double(denominator)).rounded()), denominator)
    }

    public var seconds: Double { Double(numerator) / Double(denominator) }

    public var description: String { denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)" }

    public static func + (a: Rational, b: Rational) -> Rational {
        Rational(a.numerator * b.denominator + b.numerator * a.denominator, a.denominator * b.denominator)
    }

    public static func - (a: Rational, b: Rational) -> Rational {
        Rational(a.numerator * b.denominator - b.numerator * a.denominator, a.denominator * b.denominator)
    }

    public static func * (a: Rational, b: Rational) -> Rational {
        Rational(a.numerator * b.numerator, a.denominator * b.denominator)
    }

    public static func / (a: Rational, b: Rational) -> Rational {
        Rational(a.numerator * b.denominator, a.denominator * b.numerator)
    }

    /// Compared in 128 bits, so two fine times never overflow.
    public static func < (a: Rational, b: Rational) -> Bool {
        let l = a.numerator.multipliedFullWidth(by: b.denominator)
        let r = b.numerator.multipliedFullWidth(by: a.denominator)
        return (l.high, l.low) < (r.high, r.low)
    }

    /// The whole number of `step`s in this time, rounded down.
    public func whole(_ step: Rational) -> Int64 {
        let q = self / step
        let f = q.numerator / q.denominator
        return (q.numerator < 0 && q.numerator % q.denominator != 0) ? f - 1 : f
    }

    /// This time moved back to the start of its frame.
    public func floored(to rate: FrameRate) -> Rational {
        Rational(whole(rate.frameDuration)) * rate.frameDuration
    }

    /// This time moved to the nearest frame's start.
    public func rounded(to rate: FrameRate) -> Rational {
        (self + rate.frameDuration / Rational(2)).floored(to: rate)
    }

    private static func gcd(_ a: Int64, _ b: Int64) -> Int64 {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return a
    }
}

extension Rational: Codable {
    /// Written as "n/d" (or "n" when whole), which reads plainly in the file
    /// and cannot lose precision the way a JSON number can.
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              let n = Int64(parts[0]),
              let d = parts.count == 2 ? Int64(parts[1]) : 1,
              d != 0 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a fraction: \(text)"))
        }
        self.init(n, d)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}

/// Frames a second, as a fraction: 24000/1001 is the rate people call 23.976.
public struct FrameRate: Codable, Sendable, Hashable, CustomStringConvertible {
    public var perSecond: Rational

    public init(_ perSecond: Rational) { self.perSecond = perSecond }
    public init(_ frames: Int64, per seconds: Int64 = 1) { self.perSecond = Rational(frames, seconds) }

    /// How long one frame lasts.
    public var frameDuration: Rational { Rational(1) / perSecond }

    /// The rates editors name, written as people write them.
    public var description: String {
        let value = perSecond.seconds
        let rounded = (value * 1000).rounded() / 1000
        if rounded == rounded.rounded() { return String(format: "%.0f", rounded) }
        return String(format: "%g", rounded)
    }

    public static let film = FrameRate(24000, per: 1001)
    public static let fps24 = FrameRate(24)
    public static let fps25 = FrameRate(25)
    public static let ntsc30 = FrameRate(30000, per: 1001)
    public static let fps30 = FrameRate(30)
    public static let fps50 = FrameRate(50)
    public static let ntsc60 = FrameRate(60000, per: 1001)
    public static let fps60 = FrameRate(60)
}
