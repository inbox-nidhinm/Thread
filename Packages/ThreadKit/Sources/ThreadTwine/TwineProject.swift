import CoreGraphics
import CoreVideo
import Foundation
import Synchronization
import ThreadModel
internal import MotionEditing
internal import MotionEvaluation
internal import MotionModel
internal import MotionRendering

/// A Twine project as Thread sees it: something with a size, a length and a
/// picture at every moment, see-through where nothing is drawn. Everything
/// that knows Twine's own code is in this module; the rest of Thread asks
/// here.
public struct TwineProject: Sendable {
    public static let fileExtension = "twine"

    /// Without its guides, which are Twine's canvas's alone.
    let project: MotionModel.Project
    let media: [UUID: URL]
    /// The media shown as part of the picture. Footage Thread put in as a
    /// guide (`TwineGraphics`) is among them, by its id in Thread, once it is
    /// one no longer.
    public let footage: Set<UUID>

    public static func isProject(_ url: URL) -> Bool { url.pathExtension.lowercased() == fileExtension }

    /// The file inside the package that changes with every save.
    public static func document(in package: URL) -> URL {
        package.appending(path: MotionModel.ProjectFormat.documentFileName, directoryHint: .notDirectory)
    }

    /// Reads the project as Twine opens it (`ProjectOpening`). Throws, with
    /// words to show, for a file that cannot be read or was saved by a newer
    /// Twine than the one inside Thread.
    public init(_ package: URL) throws {
        let data: Data
        do { data = try Data(contentsOf: Self.document(in: package)) } catch { throw TwineProjectError.unreadable }
        do { project = try ProjectOpening.project(from: data).withoutGuides } catch {
            if case MotionModel.ProjectFileError.newerVersion? = error as? MotionModel.ProjectFileError { throw TwineProjectError.newer }
            throw TwineProjectError.unreadable
        }
        guard project.composition.width > 0, project.composition.height > 0 else { throw TwineProjectError.unreadable }
        let folder = package.appending(path: MotionModel.ProjectFormat.mediaFolderName, directoryHint: .isDirectory)
        media = Dictionary(project.media.compactMap { asset in
            FileSafety.packageFile(asset.fileName, in: folder).map { (asset.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        func shown(_ layers: [Layer]) -> [UUID] { layers.filter(\.isVisible).flatMap { $0.mediaIDs + shown($0.children) } }
        footage = Set(shown(project.layers))
    }

    /// The facts the media library keeps. The length is whole frames, so it
    /// is exact at any rate.
    public var info: MediaInfo {
        let c = project.composition
        let rate = ThreadModel.FrameRate(Int64(c.frameRate.frames), per: Int64(c.frameRate.seconds))
        return MediaInfo(duration: Rational(Int64(c.frameCount)) * rate.frameDuration, pixelWidth: c.width, pixelHeight: c.height,
                         frameRate: rate)
    }

    var size: CGSize { CGSize(width: project.composition.width, height: project.composition.height) }

    /// `seconds` held inside the project, its last frame showing past the
    /// end. A moment a hair off one of the project's own frames is that
    /// frame's: the sequence's times come as fractions, Twine's as decimals,
    /// and the smallest slip would show the frame before a cut.
    func held(_ seconds: Double) -> Double {
        let c = project.composition
        let time = min(max(seconds, 0), c.frameRate.time(ofFrame: c.frameCount - 1))
        let frame = c.frameRate.time(ofFrame: Int((time * c.frameRate.perSecond).rounded()))
        return abs(frame - time) < 0.0001 ? frame : time
    }
}

public enum TwineProjectError: LocalizedError, Equatable {
    case unreadable
    case newer

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This Twine project could not be read."
        case .newer: "This project was saved by a newer Twine than this Thread knows. Update Thread to use it."
        }
    }
}

/// Draws one Twine project, at any moment and size, with Twine's own
/// renderer. Slow enough to keep off the main thread (a few milliseconds a
/// frame, longer with video in it). Safe from any thread, one frame at a time.
public final class TwinePainter: Sendable {
    public enum Quality: Sendable {
        /// As Twine's canvas shows motion blur.
        case preview
        /// As Twine exports it.
        case export
    }

    private struct State {
        let twine: TwineProject
        var renderer: OffscreenRenderer?
        let library: MediaLibrary
        let evaluation = EvaluationCache()
        var pool: CVPixelBufferPool?
    }

    public let size: CGSize
    private let state: Mutex<State>

    public init(_ twine: TwineProject) {
        size = twine.size
        state = Mutex(State(twine: twine, library: MediaLibrary(locate: { [media = twine.media] in media[$0] },
                                                             followsTags: twine.project.followsTags)))
    }

    /// The longest side ever drawn, in pixels.
    public static let largest: CGFloat = 4096

    /// How many pixels to draw for a clip fitted in `frame` and shown at
    /// `scale`: Twine's shapes and text are drawn afresh at every size, so a
    /// 1080p project is sharp in a 4K sequence. The long side is rounded up
    /// to a multiple of `step`, so dragging a clip's scale does not ask for
    /// a new size at every point.
    public static func pixels(of size: CGSize, fitting frame: CGSize, scale: Double, atMost most: CGFloat = largest,
                              step: CGFloat = 1) -> (width: Int, height: Int) {
        guard size.width > 0, size.height > 0 else { return (1, 1) }
        let fit = min(frame.width / size.width, frame.height / size.height) * max(scale, 0)
        let long = max(size.width, size.height)
        let k = min((fit * long / step - 0.001).rounded(.up) * step, most) / long
        return (max(Int((size.width * k).rounded()), 1), max(Int((size.height * k).rounded()), 1))
    }

    /// The project at `seconds` as a picture of its own, `side` pixels on its
    /// long side at most: for thumbnails.
    public func image(at seconds: Double, side: Int) -> CGImage? {
        let (width, height) = Self.pixels(of: size, fitting: CGSize(width: side, height: side), scale: 1)
        guard let buffer = frame(at: seconds, width: width, height: height, quality: .preview),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        return CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                         bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
    }

    /// The project at `seconds`: 8-bit sRGB, colour multiplied by
    /// see-through. Nil when the Mac cannot make the picture.
    public func frame(at seconds: Double, width: Int, height: Int, quality: Quality = .export) -> CVPixelBuffer? {
        state.withLock { state in
            autoreleasepool {
                if state.renderer?.pixelWidth != width || state.renderer?.pixelHeight != height {
                    state.renderer = OffscreenRenderer(pixelWidth: width, pixelHeight: height)
                    state.renderer?.media = state.library
                    state.pool = nil
                    CVPixelBufferPoolCreate(nil, nil, [
                        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey: width,
                        kCVPixelBufferHeightKey: height,
                        kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                        kCVPixelBufferMetalCompatibilityKey: true,
                    ] as CFDictionary, &state.pool)
                }
                guard let renderer = state.renderer, let pool = state.pool else { return nil }
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
                guard let buffer = made else { return nil }
                let scene = evaluate(state.twine.project, at: state.twine.held(seconds),
                                     motionBlur: quality == .export ? .export : .preview, cache: state.evaluation)
                renderer.render(scene, into: buffer)
                CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CGColorSpace(name: CGColorSpace.sRGB)!, .shouldPropagate)
                return buffer
            }
        }
    }
}
