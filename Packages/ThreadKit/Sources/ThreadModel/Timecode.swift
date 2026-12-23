import Foundation

/// Times written as editors read them.
public enum Timecode {
    /// Hours, minutes, seconds and frames (`00:01:02:12`), counting whole
    /// frames at the rate's nearest whole number, as non-drop-frame
    /// timecode does. Without `hours`, a time under an hour leaves them off
    /// (`01:02:12`); a longer one always has them.
    public static func string(_ time: Rational, rate: FrameRate, hours: Bool = true) -> String {
        let fps = max(1, Int64(rate.perSecond.seconds.rounded()))
        // Frames elapsed, at the true rate, rounded down.
        let frames = (time / rate.frameDuration)
        let total = frames.numerator / frames.denominator
        let f = total % fps
        let seconds = total / fps
        if !hours, seconds < 3600 { return String(format: "%02lld:%02lld:%02lld", seconds / 60, seconds % 60, f) }
        return String(format: "%02lld:%02lld:%02lld:%02lld", seconds / 3600, (seconds / 60) % 60, seconds % 60, f)
    }

    /// A time in whole seconds, as the ruler and the playhead say it: `8s`,
    /// then `1:08` past a minute and `1:02:08` past an hour.
    public static func brief(_ seconds: Double) -> String {
        // A hair over, so a time worked out in floating point just under a
        // second still reads as that second.
        let whole = Int64(max(0, seconds + 1e-6))
        if whole < 60 { return "\(whole)s" }
        if whole < 3600 { return String(format: "%lld:%02lld", whole / 60, whole % 60) }
        return String(format: "%lld:%02lld:%02lld", whole / 3600, (whole / 60) % 60, whole % 60)
    }

    /// A typed timecode, as editors take one: parts split by colons,
    /// semicolons or full stops count from the right (frames, seconds,
    /// minutes, hours), and bare digits fill pairs from the right, so `112`
    /// is 1 second 12 frames and `200` is 2 seconds. Nil for anything else.
    public static func time(_ typed: String, rate: FrameRate) -> Rational? {
        let text = typed.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        var parts: [Int64]
        if text.contains(where: { ":;.".contains($0) }) {
            let pieces = text.split(separator: /[:;.]/, omittingEmptySubsequences: false)
            guard pieces.count <= 4, pieces.allSatisfy({ $0.isEmpty || $0.allSatisfy(\.isNumber) }) else { return nil }
            parts = pieces.map { Int64($0) ?? 0 }
        } else {
            guard text.allSatisfy(\.isNumber), text.count <= 8 else { return nil }
            var digits = Substring(text)
            parts = []
            while !digits.isEmpty {
                parts.insert(Int64(digits.suffix(2))!, at: 0)
                digits = digits.dropLast(2)
            }
        }
        let fps = max(1, Int64(rate.perSecond.seconds.rounded()))
        var units: [Int64] = [1, fps, fps * 60, fps * 3600]
        var frames: Int64 = 0
        for part in parts.reversed() {
            guard let unit = units.first else { return nil }
            frames += part * unit
            units.removeFirst()
        }
        return rate.frameDuration * Rational(frames)
    }

    /// The run of digits a click at `place` (a UTF-16 offset) means: the
    /// hours, minutes, seconds or frames it lands in or beside, and the last
    /// of them past the end. Everything where there are no digits.
    public static func part(of text: String, at place: Int) -> NSRange {
        let units = Array(text.utf16), digit: (Int) -> Bool = { units.indices.contains($0) && (48...57).contains(units[$0]) }
        var start = min(max(place, 0), units.count)
        if !digit(start), !digit(start - 1) {
            guard let near = units.indices.filter(digit).min(by: { abs($0 - start) < abs($1 - start) }) else {
                return NSRange(location: 0, length: units.count)
            }
            start = near
        }
        var end = start
        while digit(start - 1) { start -= 1 }
        while digit(end) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    /// Minutes and seconds with tenths (`1:02.5`), for sound and anything
    /// without a frame rate.
    public static func clock(_ time: Rational) -> String {
        let tenths = Int64((time.seconds * 10).rounded(.down))
        let seconds = tenths / 10
        let minutes = seconds / 60
        if minutes >= 60 {
            return String(format: "%lld:%02lld:%02lld.%lld", minutes / 60, minutes % 60, seconds % 60, tenths % 10)
        }
        return String(format: "%lld:%02lld.%lld", minutes, seconds % 60, tenths % 10)
    }
}
