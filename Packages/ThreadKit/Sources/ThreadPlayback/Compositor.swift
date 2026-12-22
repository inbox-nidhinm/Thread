import CoreImage
import Foundation
import ThreadModel

/// How a sequence's picture is made at one moment, the same in the viewer
/// and in an export: the video tracks stacked bottom first on black, each
/// showing its clip at that moment or, inside a transition, the two clips
/// it joins mixed as the transition says.
public enum Compositor {
    /// The picture at `time`, `frame` large. `image` gives a clip's picture
    /// at a moment (upright, at any size; it is fitted here), or nil while
    /// it is not read yet, which makes the result incomplete.
    public static func picture(of sequence: EditSequence, at time: Rational, frame: CGRect,
                               image: (Clip, Rational) -> CIImage?) -> (picture: CIImage, complete: Bool) {
        var picture = CIImage(color: .black).cropped(to: frame)
        var complete = true
        func shot(_ clip: Clip?) -> CIImage {
            guard let clip else { return clear(frame) }
            guard let found = image(clip, time) else {
                complete = false
                return clear(frame)
            }
            return fitted(found, into: frame).composited(over: clear(frame))
        }
        for track in sequence.videoTracks where !track.isHidden {
            if let placed = track.placedTransitions.first(where: { $0.range.contains(time) }) {
                let mixed = mix(placed.outgoing.map { shot($0) }, placed.incoming.map { shot($0) }, placed.transition,
                                progress: placed.progress(at: time), frame: frame)
                picture = mixed.composited(over: picture)
            } else if let clip = track.clips.first(where: { $0.start <= time && time < $0.end }) {
                picture = shot(clip).composited(over: picture)
            }
        }
        return (picture.cropped(to: frame), complete)
    }

    /// The clips a moment needs pictures of: each track's clip there, and
    /// both clips of a transition there.
    public static func clips(of sequence: EditSequence, at time: Rational) -> [Clip] {
        var found: [Clip] = []
        for track in sequence.videoTracks where !track.isHidden {
            if let placed = track.placedTransitions.first(where: { $0.range.contains(time) }) {
                found += [placed.outgoing, placed.incoming].compactMap { $0 }
            } else if let clip = track.clips.first(where: { $0.start <= time && time < $0.end }) {
                found.append(clip)
            }
        }
        return found
    }

    /// Fitted inside `frame`, centred, as Premiere Pro's Scale to Frame
    /// Size does.
    public static func fitted(_ image: CIImage, into frame: CGRect) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, extent.width.isFinite else { return image }
        let scale = min(frame.width / extent.width, frame.height / extent.height)
        return image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: frame.minX + (frame.width - extent.width * scale) / 2,
                                               y: frame.minY + (frame.height - extent.height * scale) / 2))
    }

    /// `from` giving way to `to`, `progress` of the way through. A missing
    /// side is clear, so a lone edge fades or wipes from or to what is
    /// below; a dip at a lone edge goes the whole way from or to its colour.
    static func mix(_ outgoing: CIImage?, _ incoming: CIImage?, _ transition: Transition, progress: Double,
                    frame: CGRect) -> CIImage {
        let from = outgoing ?? clear(frame), to = incoming ?? clear(frame)
        switch transition.kind {
        case .crossDissolve:
            return dissolve(from, to, progress)
        case .dipToColour:
            let (r, g, b) = transition.rgb
            let colour = CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: frame)
            if incoming == nil { return dissolve(from, colour, progress) }
            if outgoing == nil { return dissolve(colour, to, progress) }
            return progress < 0.5 ? dissolve(from, colour, progress * 2) : dissolve(colour, to, (progress - 0.5) * 2)
        case .wipe:
            let w = frame.width * progress, h = frame.height * progress
            // Core Image's y runs up the picture.
            let shown: CGRect = switch transition.direction {
            case .left: CGRect(x: frame.maxX - w, y: frame.minY, width: w, height: frame.height)
            case .right: CGRect(x: frame.minX, y: frame.minY, width: w, height: frame.height)
            case .up: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: h)
            case .down: CGRect(x: frame.minX, y: frame.maxY - h, width: frame.width, height: h)
            }
            let rest = frame.subtracting(shown)
            return to.cropped(to: shown).composited(over: from.cropped(to: rest))
        }
    }

    private static func dissolve(_ a: CIImage, _ b: CIImage, _ t: Double) -> CIImage {
        a.applyingFilter("CIDissolveTransition", parameters: ["inputTargetImage": b, "inputTime": min(max(t, 0), 1)])
    }

    private static func clear(_ frame: CGRect) -> CIImage { CIImage(color: .clear).cropped(to: frame) }
}

private extension CGRect {
    /// What is left of this rectangle with a strip along one side taken
    /// away (the wipe's shown part always runs along a side).
    func subtracting(_ strip: CGRect) -> CGRect {
        guard strip.width > 0, strip.height > 0 else { return self }
        if strip.width >= width {
            return strip.minY > minY ? CGRect(x: minX, y: minY, width: width, height: strip.minY - minY)
                : CGRect(x: minX, y: strip.maxY, width: width, height: maxY - strip.maxY)
        }
        return strip.minX > minX ? CGRect(x: minX, y: minY, width: strip.minX - minX, height: height)
            : CGRect(x: strip.maxX, y: minY, width: maxX - strip.maxX, height: height)
    }
}
