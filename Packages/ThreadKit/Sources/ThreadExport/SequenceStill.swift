import CoreImage
import Foundation
import ImageIO
import ThreadModel
import ThreadPlayback
import UniformTypeIdentifiers

/// One frame of a sequence as a picture, drawn as an export draws it: the
/// home screen's picture of a project. Taking one costs nothing; `png`
/// reads the files, so it belongs off the main thread.
public struct SequenceStill: Sendable {
    /// What the frame shows. Two stills with the same content draw the same
    /// picture, so an edit elsewhere on the timeline need not draw it again.
    public struct Content: Sendable, Equatable {
        var format: SequenceFormat
        var time: Rational
        var clips: [Clip]
        var transitions: [PlacedTransition]
        var files: [UUID: URL]
    }

    public let content: Content
    private let sequence: EditSequence
    private let media: [UUID: ExportMedia]

    /// `file` finds a clip's file; it is asked only for those in the frame.
    public init(_ sequence: EditSequence, at time: Rational, file: (UUID) -> ExportMedia?) {
        self.sequence = sequence
        let clips = Compositor.clips(of: sequence, at: time)
        var media: [UUID: ExportMedia] = [:]
        for id in Set(clips.map(\.mediaID)) { media[id] = file(id) }
        self.media = media
        content = Content(format: sequence.format, time: time, clips: clips,
                          transitions: sequence.videoTracks.filter { !$0.isHidden }
                              .compactMap { $0.placedTransitions.first { $0.range.contains(time) } },
                          files: media.mapValues(\.url))
    }

    /// The whole frame's size, in pixels.
    public var size: (width: Int, height: Int) { (content.format.width, content.format.height) }

    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                                                     .cacheIntermediates: false])

    /// The picture, `longSide` pixels at most; nil when a file it needs is
    /// missing or cannot be read.
    public func png(longSide: Int) -> Data? {
        guard let image = image(longSide: longSide) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The same, not yet a file's bytes.
    public func image(longSide: Int) -> CGImage? {
        autoreleasepool {
            let format = content.format
            guard format.width > 0, format.height > 0, content.clips.allSatisfy({ media[$0.mediaID] != nil }) else { return nil }
            let scale = min(Double(longSide) / Double(max(format.width, format.height)), 1)
            let frame = CGRect(x: 0, y: 0, width: max((Double(format.width) * scale).rounded(), 1),
                               height: max((Double(format.height) * scale).rounded(), 1))
            let pictures = Pictures(media: media, frame: format.frameRate.frameDuration, size: frame.size)
            var (picture, complete) = Compositor.picture(of: sequence, at: content.time, frame: frame, twine: pictures.twine) { clip, time in
                pictures.image(for: clip, at: time)
            }
            guard complete else { return nil }
            if format.dynamicRange.isHDR {
                picture = picture.applyingFilter("CIToneMapHeadroom", parameters: ["inputTargetHeadroom": 1.0])
            }
            return Self.context.createCGImage(picture, from: frame, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
    }
}
