import CoreGraphics
import Foundation
import ThreadModel
internal import MotionEditing
internal import MotionEvaluation
internal import MotionModel

/// The Twine project Add Graphics in Twine makes for a clip: the size and
/// rate of the sequence, the clip's length, nothing behind it, and the
/// clip's footage at the back as a guide, locked, sitting in the frame as
/// the clip does. A guide shows on Twine's canvas and never in Thread.
public struct TwineGraphics: Sendable {
    /// The clip's footage. In the Twine project it keeps the id it has in
    /// the Thread one: that is how Thread knows the footage when it stops
    /// being a guide, and hides the clip it came from.
    public struct Footage: Sendable {
        public var id: UUID
        public var url: URL
        public var name: String
        public var width: Int
        public var height: Int
        /// The file's length in seconds; nil for a picture.
        public var length: Double?
        /// Where in the file the clip starts, in seconds.
        public var start: Double
        /// Heard in Twine's own playback, to time graphics to. Thread hears
        /// the clip's sound, never this one.
        public var isHeard: Bool
        /// The file's mark, for Twine to know the file by.
        public var mark: String

        public init(id: UUID, url: URL, name: String, width: Int, height: Int, length: Double?, start: Double, isHeard: Bool, mark: String) {
            self.id = id
            self.url = url
            self.name = name
            self.width = width
            self.height = height
            self.length = length
            self.start = start
            self.isHeard = isHeard
            self.mark = mark
        }
    }

    public var format: SequenceFormat
    public var length: Rational
    public var footage: Footage
    public var transform: ClipTransform

    public init(format: SequenceFormat, length: Rational, footage: Footage, transform: ClipTransform) {
        self.format = format
        self.length = length
        self.footage = footage
        self.transform = transform
    }

    /// Whether Twine can hold a picture this large as it is.
    public static func holdsPicture(width: Int, height: Int) -> Bool {
        FileSafety.pictureFits(width: Double(width), height: Double(height))
    }

    /// Writes the project at `package`, which must not exist yet. The
    /// footage goes into the package, as every file of a Twine project does:
    /// on the same disk that takes no time and no space. Nothing is left
    /// behind when it fails.
    public func write(to package: URL) throws {
        let files = FileManager.default
        let ending = footage.url.pathExtension
        let fileName = footage.id.uuidString + (ending.isEmpty ? "" : "." + ending)
        let media = package.appending(path: MotionModel.ProjectFormat.mediaFolderName, directoryHint: .isDirectory)
        guard !files.fileExists(atPath: package.path) else { throw CocoaError(.fileWriteFileExists) }
        do {
            try files.createDirectory(at: media, withIntermediateDirectories: true)
            try files.copyItem(at: footage.url.resolvingSymlinksInPath(), to: media.appending(path: fileName))
            try MotionModel.ProjectFormat.encode(project(fileName: fileName)).write(to: TwineProject.document(in: package), options: .atomic)
        } catch {
            try? files.removeItem(at: package)
            throw error
        }
    }

    private func project(fileName: String) -> MotionModel.Project {
        let rate = format.frameRate.perSecond
        let seconds = length.seconds
        let isPicture = footage.length == nil
        let asset = MotionModel.MediaAsset(id: footage.id, kind: isPicture ? .image : .video, fileName: fileName, originalName: footage.name,
                                           contentHash: footage.mark, pixelWidth: footage.width, pixelHeight: footage.height,
                                           duration: footage.length, hasAudio: footage.isHeard, followsTags: !isPicture)
        let (guide, shown) = layers(isPicture: isPicture)
        var project = MotionModel.Project(
            composition: Composition(width: format.width, height: format.height,
                                     frameRate: MotionModel.FrameRate(frames: Int(rate.numerator), seconds: Int(rate.denominator)),
                                     duration: seconds, background: Background(color: .white, isTransparent: true)),
            layers: [guide], media: [asset])
        if !isPicture {
            project.actions = [Action(target: shown, start: 0, duration: seconds, name: "Play",
                                      spec: .play(PlayAction(trimStart: footage.start)))]
        }
        return project
    }

    /// The guide, and the id of the layer in it that shows the footage: the
    /// same one, or for a cropped clip the one inside a frame that crops it.
    /// It is placed as `Compositor` places the clip: fitted, mirrored and
    /// cropped, then sized and turned about its middle, and moved.
    private func layers(isPicture: Bool) -> (guide: Layer, shown: UUID) {
        let t = transform.held
        let frame = Size2(Double(format.width), Double(format.height))
        let fit = min(frame.width / Double(max(footage.width, 1)), frame.height / Double(max(footage.height, 1))) * t.scale
        let size = Size2(Double(footage.width) * fit, Double(footage.height) * fit)
        let middle = Vec2(frame.width / 2 + t.x, frame.height / 2 + t.y)
        let content: LayerContent = isPicture ? .shape(LayerFactory.picture(footage.id))
            : .video(VideoContent(mediaID: footage.id, isMuted: !footage.isHeard))
        let name = (footage.name as NSString).deletingPathExtension
        var shown = Layer(name: name, content: content, size: size, position: middle)
        shown.transform.scale = Vec2(t.isFlippedHorizontally ? -1 : 1, t.isFlippedVertically ? -1 : 1)
        var guide = shown
        if t.cropLeft + t.cropRight + t.cropTop + t.cropBottom > 0 {
            let kept = Size2(max(size.width * (1 - t.cropLeft - t.cropRight), 1), max(size.height * (1 - t.cropTop - t.cropBottom), 1))
            // From the clip's middle to the middle of what is kept, turned
            // as the clip is.
            let off = Vec2(size.width * (t.cropLeft - t.cropRight) / 2, size.height * (t.cropTop - t.cropBottom) / 2)
            let turn = t.rotation * .pi / 180
            shown.transform.position = Vec2(size.width / 2 - size.width * t.cropLeft, size.height / 2 - size.height * t.cropTop)
            guide = LayerFactory.frame(in: Box(minX: 0, minY: 0, maxX: kept.width, maxY: kept.height), name: name)
            if case .group(var group) = guide.content {
                group.frame?.fills = []
                group.children = [shown]
                guide.content = .group(group)
            }
            guide.transform.position = Vec2(middle.x + off.x * cos(turn) - off.y * sin(turn), middle.y + off.x * sin(turn) + off.y * cos(turn))
        }
        guide.transform.rotation = t.rotation
        guide.opacity = t.opacity
        guide.isGuide = true
        guide.isLocked = true
        return (guide, shown.id)
    }
}
