import Foundation

/// Which part of its file a clip shows, at any speed and either way round.
/// Every edit that moves a clip's edges or cuts it goes through these, so
/// speed and reversing hold everywhere: trims, splits, overwrites, slips.
extension Clip {
    /// One frame of the file held for the clip's whole length.
    public var isFreeze: Bool { speed == .zero }

    /// How much of the file the clip shows.
    public var sourceLength: Rational { duration * speed }
    public var sourceEnd: Rational { sourceStart + sourceLength }

    /// The moment of the file shown at `time` in the sequence. `frame` is
    /// the sequence's frame length: a reversed clip's first frame shows the
    /// last frame of its footage. Outside the clip (a transition reaching
    /// past it) this runs on into the file's footage beyond, or before zero
    /// where there is none, which readers hold to the file's first frame.
    public func sourceTime(at time: Rational, frame: Rational) -> Rational {
        let into = time - start
        if isReversed { return sourceEnd - (into + frame) * speed }
        return sourceStart + into * speed
    }

    /// How much longer the clip's start can be made, in sequence time,
    /// before its footage runs out. Nil: no end (a freeze frame, or a
    /// reversed picture, or a text, which has no footage).
    public func headRoom(file: Rational?) -> Rational? {
        guard speed > .zero, text == nil else { return nil }
        if isReversed { return file.map { max(.zero, ($0 - sourceEnd) / speed) } }
        return sourceStart / speed
    }

    /// How much longer its end can be made. Nil: no end (a picture, a
    /// freeze frame).
    public func tailRoom(file: Rational?) -> Rational? {
        guard speed > .zero else { return nil }
        if isReversed { return sourceStart / speed }
        return file.map { max(.zero, ($0 - sourceEnd) / speed) }
    }

    /// Moves the start by `offset` (later shortens), the end staying put
    /// and the footage staying where it was in time.
    public mutating func trimStart(_ offset: Rational) {
        start = start + offset
        duration = duration - offset
        if !isReversed, text == nil { sourceStart = sourceStart + offset * speed }
    }

    /// Moves the end by `offset` (later lengthens).
    public mutating func trimEnd(_ offset: Rational) {
        duration = duration + offset
        if isReversed { sourceStart = sourceStart - offset * speed }
    }

    /// Shows a later part of the file (an earlier one for a negative
    /// offset), in sequence time; the clip stays where it is.
    public mutating func slip(_ offset: Rational) {
        sourceStart = isReversed ? sourceStart - offset * speed : sourceStart + offset * speed
    }

    /// The clip cut in two at `time`, inside it. The second half is a clip
    /// of its own (new id) with no link: callers link it as they need. The
    /// first keeps the transition at the start, the second the one at the
    /// end.
    public func cut(at time: Rational) -> (Clip, Clip) {
        var left = self
        left.trimEnd(time - end)
        left.transitionOut = nil
        var right = Clip(mediaID: mediaID, start: start, sourceStart: sourceStart, duration: duration, linkID: nil, volume: volume,
                         speed: speed, isReversed: isReversed, transform: transform, transitionIn: nil, transitionOut: transitionOut)
        right.text = text
        right.trimStart(time - start)
        return (left, right)
    }
}
