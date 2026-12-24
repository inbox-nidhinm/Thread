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
    /// it is not read yet, which makes the result incomplete. A text's is in
    /// the sequence's pixels about its own middle, and is not fitted. `twine` is
    /// nil but for Twine's clips, which are laid over what is below as Twine
    /// would; for them it says which media the project shows, whose own
    /// clips below are not drawn (`Graphics.swift`).
    public static func picture(of sequence: EditSequence, at time: Rational, frame: CGRect, twine: (Clip) -> Set<UUID>? = { _ in nil },
                               image: (Clip, Rational) -> CIImage?) -> (picture: CIImage, complete: Bool) {
        var picture = CIImage(color: .black).cropped(to: frame)
        var complete = true
        // Transforms are in the sequence's pixels, whatever size is drawn.
        let unit = frame.width / CGFloat(max(sequence.format.width, 1))
        // What each track shows, and the footage shown by those above it.
        let showing = sequence.videoTracks.map { $0.isHidden ? [] : clips(on: $0, at: time) }
        var hidden = Array(repeating: Set<UUID>(), count: showing.count)
        for i in showing.indices.dropLast().reversed() {
            hidden[i] = hidden[i + 1].union(showing[i + 1].flatMap { twine($0) ?? [] })
        }
        func shot(_ clip: Clip?, _ track: Int) -> CIImage {
            guard let clip, !hidden[track].contains(clip.mediaID) else { return clear(frame) }
            guard let found = image(clip, time) else {
                complete = false
                return clear(frame)
            }
            return placed(found, clip.transform, into: frame, unit: unit, isText: clip.text != nil).composited(over: clear(frame))
        }
        for (i, track) in sequence.videoTracks.enumerated() where !track.isHidden {
            if let placed = track.placedTransitions.first(where: { $0.range.contains(time) }) {
                let mixed = mix(placed.outgoing.map { shot($0, i) }, placed.incoming.map { shot($0, i) }, placed.transition,
                                progress: placed.progress(at: time), frame: frame)
                picture = lay(mixed, over: picture, asTwine: [placed.outgoing, placed.incoming].contains { $0.flatMap(twine) != nil })
            } else if let clip = track.clips.first(where: { $0.start <= time && time < $0.end }) {
                picture = lay(shot(clip, i), over: picture, asTwine: twine(clip) != nil)
            }
        }
        return (picture.cropped(to: frame), complete)
    }

    /// `top` over `below`. Core Image mixes see-through colour as light adds
    /// up; Twine, as Figma and browsers do, mixes the sRGB numbers, in which
    /// half-clear black over white is a middle grey (128) and not a light one
    /// (188). A Twine clip mixed Core Image's way had thin shadows and heavy
    /// light text, so both are put in sRGB numbers, laid together, and
    /// brought back. The curve runs on past white both ways, so HDR
    /// highlights below come through as they were.
    static func lay(_ top: CIImage, over below: CIImage, asTwine: Bool) -> CIImage {
        guard asTwine else { return top.composited(over: below) }
        return top.applyingFilter("CILinearToSRGBToneCurve")
            .composited(over: below.applyingFilter("CILinearToSRGBToneCurve"))
            .applyingFilter("CISRGBToneCurveToLinear")
    }

    /// The clips a moment needs pictures of: each track's clip there, and
    /// both clips of a transition there.
    public static func clips(of sequence: EditSequence, at time: Rational) -> [Clip] {
        sequence.videoTracks.filter { !$0.isHidden }.flatMap { clips(on: $0, at: time) }
    }

    private static func clips(on track: Track, at time: Rational) -> [Clip] {
        if let placed = track.placedTransitions.first(where: { $0.range.contains(time) }) {
            return [placed.outgoing, placed.incoming].compactMap { $0 }
        }
        return track.clips.first { $0.start <= time && time < $0.end }.map { [$0] } ?? []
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

    /// Fitted, then as the clip's transform has it: mirrored and cropped,
    /// then sized and turned about its middle, moved, and made see-through.
    /// `unit` is how big one of the sequence's pixels is drawn.
    static func placed(_ image: CIImage, _ transform: ClipTransform, into frame: CGRect, unit: CGFloat, isText: Bool = false) -> CIImage {
        func sized(_ image: CIImage) -> CIImage {
            guard isText else { return fitted(image, into: frame) }
            return image.transformed(by: CGAffineTransform(scaleX: unit, y: unit).concatenating(.init(translationX: frame.midX.rounded(), y: frame.midY.rounded())))
        }
        guard !transform.isIdentity else { return sized(image).cropped(to: frame) }
        let t = transform.held
        var picture = image
        if t.isFlippedHorizontally || t.isFlippedVertically {
            picture = picture.transformed(by: CGAffineTransform(scaleX: t.isFlippedHorizontally ? -1 : 1, y: t.isFlippedVertically ? -1 : 1))
        }
        picture = sized(picture)
        let box = picture.extent
        guard box.width > 0, box.height > 0, box.width.isFinite else { return picture }
        // Core Image's y runs up the picture: the foot is at minY.
        let kept = CGRect(x: box.minX + box.width * t.cropLeft, y: box.minY + box.height * t.cropBottom,
                          width: box.width * (1 - t.cropLeft - t.cropRight), height: box.height * (1 - t.cropTop - t.cropBottom))
        guard kept.width > 0.01, kept.height > 0.01, t.opacity > 0 else { return clear(frame) }
        if kept != box { picture = picture.cropped(to: kept) }
        // An upright text lands on whole pixels, as it was drawn, or its
        // letters would be smeared over two.
        func whole(_ v: CGFloat) -> CGFloat { isText && t.rotation == 0 ? v.rounded() : v }
        let place = CGAffineTransform(translationX: -box.midX, y: -box.midY)
            .concatenating(CGAffineTransform(scaleX: t.scale, y: t.scale))
            .concatenating(CGAffineTransform(rotationAngle: -t.rotation * .pi / 180))
            .concatenating(CGAffineTransform(translationX: whole(box.midX + t.x * unit), y: whole(box.midY - t.y * unit)))
        if !place.isIdentity { picture = picture.transformed(by: place) }
        if t.opacity < 1 {
            picture = picture.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: t.opacity)])
        }
        return picture.cropped(to: frame)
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
