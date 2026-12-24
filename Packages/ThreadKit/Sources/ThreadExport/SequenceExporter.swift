import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Synchronization
import ThreadModel
import ThreadPlayback
import ThreadTwine

/// Stops an export from anywhere.
public final class ExportJob: Sendable {
    private let stopped = Mutex(false)
    public init() {}
    public func cancel() { stopped.withLock { $0 = true } }
    public var isCancelled: Bool { stopped.withLock { $0 } }
}

public enum ExportError: LocalizedError, Equatable {
    case missing(String)
    case nothing
    case cannotWrite(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .missing(let name): "\(name) cannot be found, so the export cannot include it."
        case .nothing: "There is nothing in that stretch to export."
        case .cannotWrite(let why): "The movie could not be written: \(why)"
        case .cancelled: "The export was stopped."
        }
    }
}

/// A file the export reads, and what kind it is.
public struct ExportMedia: Sendable {
    public var url: URL
    public var kind: MediaKind
    public var name: String

    public init(url: URL, kind: MediaKind, name: String) {
        self.url = url
        self.kind = kind
        self.name = name
    }
}

/// Writes a stretch of a sequence to a movie, frame by frame, as the viewer
/// draws it (each video track's clip fitted in the frame, upper tracks over
/// lower), with the sound playback hears. Never tied to a clock, so an
/// export is the same every time. Run it off the main thread: it waits on
/// the writer.
public enum SequenceExporter {
    public static func export(_ sequence: EditSequence, media: [UUID: ExportMedia], settings: ExportSettings, to url: URL,
                              job: ExportJob, progress: @Sendable (Double) -> Void) throws {
        let format = sequence.format
        let rate = format.frameRate
        let range = settings.range
        let frames = Int((range.upperBound - range.lowerBound).whole(rate.frameDuration))
        guard frames > 0 else { throw ExportError.nothing }

        // Every clip the stretch shows or plays must have its file.
        let needed = sequence.videoTracks.filter { !$0.isHidden }.flatMap(\.clips)
            + (settings.sound ? sequence.audioTracks.flatMap(\.clips) : [])
        for clip in needed where clip.start < range.upperBound && clip.end > range.lowerBound && media[clip.mediaID] == nil && clip.text == nil {
            throw ExportError.missing("A file")
        }

        let (width, height) = settings.pixels(for: format)
        let dynamicRange = settings.dynamicRange(for: format)
        try? FileManager.default.removeItem(at: url)
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: url, fileType: settings.kind.fileType) } catch {
            throw ExportError.cannotWrite(error.localizedDescription)
        }

        // The picture.
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings(settings.kind, width: width, height: height,
                                                                                         rate: rate, range: dynamicRange))
        video.expectsMediaDataInRealTime = false
        let pixelFormat = dynamicRange.isHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(video) else { throw ExportError.cannotWrite("the picture's settings were refused") }
        writer.add(video)

        // The sound, when asked for and there is any.
        var mix: MixReader?
        var audio: AVAssetWriterInput?
        if settings.sound {
            let sources = sequence.soundSources { media[$0]?.url }
            let length = (range.upperBound - range.lowerBound).seconds
            if let reader = MixReader(sources, from: range.lowerBound.seconds, length: length) {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings(settings.kind))
                input.expectsMediaDataInRealTime = false
                if writer.canAdd(input) {
                    writer.add(input)
                    audio = input
                    mix = reader
                }
            }
        }

        guard writer.startWriting() else { throw ExportError.cannotWrite(writer.error?.localizedDescription ?? "it would not start") }
        writer.startSession(atSourceTime: .zero)

        let space = colourSpace(dynamicRange)
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                                          .cacheIntermediates: false])
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let pictures = Pictures(media: media, format: format, size: frame.size)
        // Opened before anything is written, so one that cannot be read
        // stops the export rather than leaving its place empty.
        for clip in needed where clip.start < range.upperBound && clip.end > range.lowerBound {
            if let name = pictures.unreadable(clip) { throw ExportError.missing(name) }
        }
        let offset = range.lowerBound.seconds
        var soundDone = audio == nil
        var soundTime = 0.0

        func fail(_ error: ExportError) -> ExportError {
            writer.cancelWriting()
            mix?.cancel()
            try? FileManager.default.removeItem(at: url)
            return error
        }

        // Picture and sound are fed in turn, each as the writer takes it:
        // waiting on one while the writer waits on the other would stall.
        var n = 0
        var videoDone = false
        while !videoDone || !soundDone {
            // Each frame's temporary objects are given back as it ends.
            // Without this they stay until the export does, every decoded
            // picture with them (28 MB for a 4K frame): some 17 GB for a 17
            // second sequence, and the Mac stalls making room for it.
            let moved = try autoreleasepool {
                if job.isCancelled { throw fail(.cancelled) }
                if writer.status == .failed { throw fail(.cannotWrite(writer.error?.localizedDescription ?? "")) }
                var moved = false
                if !videoDone, video.isReadyForMoreMediaData {
                    let time = range.lowerBound + Rational(Int64(n)) * rate.frameDuration
                    let stamp = CMTime(value: Int64(n) * rate.frameDuration.numerator, timescale: CMTimeScale(rate.frameDuration.denominator))
                    var picture = Compositor.picture(of: sequence, at: time, frame: frame, twine: pictures.twine) { clip, time in
                        pictures.image(for: clip, at: time)
                    }.picture
                    if !dynamicRange.isHDR && format.dynamicRange.isHDR {
                        // Brought down to SDR's brightness rather than clipped.
                        picture = picture.applyingFilter("CIToneMapHeadroom", parameters: ["inputTargetHeadroom": 1.0])
                    }
                    guard let pool = adaptor.pixelBufferPool else { throw fail(.cannotWrite("no frames to draw into")) }
                    var made: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
                    guard let buffer = made else { throw fail(.cannotWrite("no frame to draw into")) }
                    tag(buffer, dynamicRange)
                    // SDR is written on the same curve footage tagged so is
                    // read on. The Rec. 709 space by name has another, and
                    // every export came out lighter than its footage.
                    let space = dynamicRange.isHDR ? space : CVImageBufferCreateColorSpaceFromAttachments(
                        CVBufferCopyAttachments(buffer, .shouldPropagate) ?? [:] as CFDictionary)?.takeRetainedValue() ?? space
                    context.render(picture, to: buffer, bounds: frame, colorSpace: space)
                    pictures.frameDrawn()
                    guard adaptor.append(buffer, withPresentationTime: stamp) else {
                        throw fail(.cannotWrite(writer.error?.localizedDescription ?? "a frame was refused"))
                    }
                    n += 1
                    progress(Double(n) / Double(frames))
                    if n == frames {
                        videoDone = true
                        video.markAsFinished()
                    }
                    moved = true
                }
                // Sound kept up to a second ahead of the picture.
                let pictureTime = Double(n) * rate.frameDuration.seconds
                if !soundDone, let audio, let mix, audio.isReadyForMoreMediaData, videoDone || soundTime < pictureTime + 1 {
                    if let piece = mix.next() {
                        guard let restamped = restamp(piece.buffer, by: -offset), audio.append(restamped) else {
                            throw fail(.cannotWrite(writer.error?.localizedDescription ?? "the sound was refused"))
                        }
                        soundTime = piece.time - offset + piece.duration
                    } else {
                        soundDone = true
                        audio.markAsFinished()
                    }
                    moved = true
                }
                return moved
            }
            if !moved { Thread.sleep(forTimeInterval: 0.001) }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frames) * rate.frameDuration.numerator,
                                               timescale: CMTimeScale(rate.frameDuration.denominator)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw fail(.cannotWrite(writer.error?.localizedDescription ?? "it did not finish")) }
    }

    // MARK: Settings

    static func videoSettings(_ kind: ExportSettings.Kind, width: Int, height: Int, rate: FrameRate,
                              range: DynamicRange) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colourProperties(range),
        ]
        let pixelsPerSecond = Double(width * height) * rate.perSecond.seconds
        switch kind {
        case .h264:
            settings[AVVideoCodecKey] = AVVideoCodecType.h264
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoAverageBitRateKey: Int(pixelsPerSecond * 0.15),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: rate.perSecond.seconds,
            ]
        case .hevc:
            settings[AVVideoCodecKey] = AVVideoCodecType.hevc
            var compression: [String: Any] = [
                AVVideoAverageBitRateKey: Int(pixelsPerSecond * 0.12),
                AVVideoExpectedSourceFrameRateKey: rate.perSecond.seconds,
            ]
            if range.isHDR { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            settings[AVVideoCompressionPropertiesKey] = compression
        case .proRes:
            settings[AVVideoCodecKey] = AVVideoCodecType.proRes422HQ
        }
        return settings
    }

    static func audioSettings(_ kind: ExportSettings.Kind) -> [String: Any] {
        if kind == .proRes {
            return [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: MixReader.rate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        }
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: MixReader.rate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000,
        ]
    }

    static func colourProperties(_ range: DynamicRange) -> [String: String] {
        switch range {
        case .sdr:
            [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
             AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
             AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        case .hlg:
            [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
             AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
             AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        case .pq:
            [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
             AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
             AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
        }
    }

    static func colourSpace(_ range: DynamicRange) -> CGColorSpace {
        switch range {
        case .sdr: CGColorSpace(name: CGColorSpace.itur_709)!
        case .hlg: CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
        case .pq: CGColorSpace(name: CGColorSpace.itur_2100_PQ)!
        }
    }

    /// The frame says what it holds, so Core Image and the encoder agree.
    private static func tag(_ buffer: CVPixelBuffer, _ range: DynamicRange) {
        let p = colourProperties(range)
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, p[AVVideoColorPrimariesKey]! as CFString, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, p[AVVideoTransferFunctionKey]! as CFString, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, p[AVVideoYCbCrMatrixKey]! as CFString, .shouldPropagate)
    }

    private static func restamp(_ buffer: CMSampleBuffer, by seconds: Double) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(buffer, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        timing.presentationTimeStamp = CMTimeAdd(timing.presentationTimeStamp, CMTime(seconds: seconds, preferredTimescale: 48000))
        timing.decodeTimeStamp = .invalid
        var out: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: buffer, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &out)
        return out
    }
}

/// The picture of each clip on screen: a video's frames read in order from
/// where it is first needed (backwards a stretch at a time for a reversed
/// clip), a picture's file read once.
final class Pictures {
    private let media: [UUID: ExportMedia]
    private let frameLength: Rational
    /// The size of the picture being made.
    private let size: CGSize
    /// How big one of the sequence's pixels is drawn.
    private let density: Double
    private var readers: [UUID: ClipFrames] = [:]
    private var stills: [URL: CIImage] = [:]
    /// Twine projects open, by clip: two clips of one project each keep
    /// their own, so neither sends the other's video back and forth.
    private var painters: [UUID: TwinePainter] = [:]
    private var projects: [URL: TwineProject] = [:]
    /// The clips asked for since the last frame was drawn.
    private var shown: Set<UUID> = []

    init(media: [UUID: ExportMedia], format: SequenceFormat, size: CGSize) {
        density = size.width / Double(max(format.width, 1))
        self.media = media
        self.size = size
        frameLength = format.frameRate.frameDuration
    }

    /// For a Twine clip, the media its project shows, and for a text, which
    /// is laid over as Twine's are, none; nil for any other.
    func twine(_ clip: Clip) -> Set<UUID>? {
        if clip.text != nil { return [] }
        guard let file = media[clip.mediaID], file.kind == .twine else { return nil }
        return project(file.url)?.footage ?? []
    }

    private func project(_ url: URL) -> TwineProject? {
        if let known = projects[url] { return known }
        projects[url] = try? TwineProject(url)
        return projects[url]
    }

    /// The name of a clip's Twine project when it cannot be read.
    func unreadable(_ clip: Clip) -> String? {
        guard let file = media[clip.mediaID], file.kind == .twine, project(file.url) == nil else { return nil }
        return file.name
    }

    func image(for clip: Clip, at time: Rational) -> CIImage? {
        if let text = clip.text { return TextPainter.picture(of: text, density: density * clip.transform.held.scale) }
        guard let file = media[clip.mediaID] else { return nil }
        switch file.kind {
        case .image:
            if let known = stills[file.url] { return known }
            let image = CIImage(contentsOf: file.url, options: [.applyOrientationProperty: true])
            stills[file.url] = image
            return image
        case .video:
            // Before the file's start (a transition's incoming clip with no
            // footage there) its first frame holds; past its end, its last.
            let seconds = max(clip.sourceTime(at: time, frame: frameLength).seconds, 0)
            shown.insert(clip.id)
            if readers[clip.id] == nil { readers[clip.id] = ClipFrames(file.url, backwards: clip.isReversed) }
            return readers[clip.id]?.frame(at: seconds)
        case .twine:
            guard let project = project(file.url) else { return nil }
            shown.insert(clip.id)
            let painter = painters[clip.id] ?? TwinePainter(project)
            painters[clip.id] = painter
            let (width, height) = TwinePainter.pixels(of: painter.size, fitting: size, scale: clip.transform.held.scale)
            return painter.frame(at: clip.sourceTime(at: time, frame: frameLength).seconds, width: width, height: height)
                .map { CIImage(cvPixelBuffer: $0) }
        case .audio:
            return nil
        }
    }

    /// Lets go of the readers this frame did not use. A clip is on screen in
    /// one unbroken stretch, its transitions included, so one missing from a
    /// frame has been passed. Each open reader holds a decoder and full-size
    /// frames read ahead.
    func frameDrawn() {
        readers = readers.filter { shown.contains($0.key) }
        painters = painters.filter { shown.contains($0.key) }
        shown.removeAll(keepingCapacity: true)
    }
}

/// One clip's frames. Read forwards, it keeps only the frames around the
/// moment asked for; asked for an earlier moment than it holds (a reversed
/// clip, or a transition's incoming clip), it starts again a little before.
private final class ClipFrames {
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let orientation: CGImagePropertyOrientation
    private let backwards: Bool
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var kept: [(time: Double, image: CIImage)] = []
    private var exhausted = false
    /// How far back a reversed clip reads at a time.
    private let stretch = 0.5
    private let slack = 0.0005

    init?(_ url: URL, backwards: Bool) {
        asset = AVURLAsset(url: url)
        guard let (track, transform) = Self.videoTrack(of: asset) else { return nil }
        self.track = track
        self.backwards = backwards
        orientation = Self.orientation(transform)
    }

    deinit {
        if reader?.status == .reading { reader?.cancelReading() }
    }

    /// The frame showing at `seconds` in the file: the last that starts at
    /// or before it.
    func frame(at seconds: Double) -> CIImage? {
        if reader == nil || kept.first.map({ seconds < $0.time - slack }) == true {
            open(from: seconds - (backwards ? stretch : 0.5), to: backwards ? kept.first?.time : nil)
        }
        // Read on until the frame after `seconds` is in hand.
        while !exhausted, kept.last.map({ $0.time <= seconds + slack }) ?? true {
            guard let next = pull() else { break }
            kept.append(next)
        }
        guard let index = kept.lastIndex(where: { $0.time <= seconds + slack }) else { return kept.first?.image }
        let found = kept[index].image
        // Forwards, what is behind is not needed again; backwards, what is
        // ahead is not.
        if backwards {
            kept.removeSubrange(min(index + 2, kept.count)...)
        } else {
            kept.removeSubrange(..<index)
        }
        return found
    }

    private func open(from start: Double, to stop: Double?) {
        if reader?.status == .reading { reader?.cancelReading() }
        kept = []
        exhausted = false
        guard let reader = try? AVAssetReader(asset: asset) else {
            exhausted = true
            return
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        // Frames held a while (backwards) must not be the reader's own.
        output.alwaysCopiesSampleData = backwards
        let from = CMTime(seconds: max(start, 0), preferredTimescale: 90000)
        reader.timeRange = stop.map { CMTimeRange(start: from, end: CMTime(seconds: $0 + 0.05, preferredTimescale: 90000)) }
            ?? CMTimeRange(start: from, duration: .positiveInfinity)
        guard reader.canAdd(output) else {
            exhausted = true
            return
        }
        reader.add(output)
        guard reader.startReading() else {
            exhausted = true
            return
        }
        self.reader = reader
        self.output = output
    }

    private func pull() -> (time: Double, image: CIImage)? {
        while !exhausted {
            guard let sample = output?.copyNextSampleBuffer() else {
                exhausted = true
                return nil
            }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
            return (CMSampleBufferGetPresentationTimeStamp(sample).seconds, image)
        }
        return nil
    }

    private static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (t.a.rounded(), t.b.rounded(), t.c.rounded(), t.d.rounded()) {
        case (0, 1, -1, 0): .right
        case (-1, 0, 0, -1): .down
        case (0, -1, 1, 0): .left
        default: .up
        }
    }

    /// The file's picture track and its turn. Loading is asynchronous; the
    /// export runs on its own thread, so it waits here.
    private static func videoTrack(of asset: AVURLAsset) -> (AVAssetTrack, CGAffineTransform)? {
        let box = Box()
        let wait = DispatchSemaphore(value: 0)
        let held = AssetBox(asset: asset)
        Task.detached {
            if let track = try? await held.asset.loadTracks(withMediaType: .video).first {
                box.track = track
                box.transform = (try? await track.load(.preferredTransform)) ?? .identity
            }
            wait.signal()
        }
        wait.wait()
        return box.track.map { ($0, box.transform) }
    }
}

private final class Box: @unchecked Sendable {
    var track: AVAssetTrack?
    var transform: CGAffineTransform = .identity
}

private struct AssetBox: @unchecked Sendable {
    let asset: AVURLAsset
}
