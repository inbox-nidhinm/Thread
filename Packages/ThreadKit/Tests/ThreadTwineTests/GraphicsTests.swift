import AVFoundation
import CoreImage
import Foundation
import MotionEditing
import MotionModel
import Testing
@testable import ThreadExport
@testable import ThreadMedia
@testable import ThreadModel
@testable import ThreadPlayback
@testable import ThreadTwine

/// Add Graphics in Twine: the project it makes, the footage in it lying just
/// where the clip does, and the clip hidden once that footage is no longer a
/// guide.
@Suite(.serialized) struct GraphicsTests {
    static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "thread-graphics-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// 300 by 200: red with a green left third and a blue top strip.
    static let picture: URL = {
        let url = folder.appending(path: "Photo.png")
        let all = CGRect(x: 0, y: 0, width: 300, height: 200)
        let image = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 160, width: 300, height: 40))
            .composited(over: CIImage(color: .green).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 200)))
            .composited(over: CIImage(color: .red).cropped(to: all))
        try! CIContext().writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return url
    }()

    /// 3 seconds at 30 fps, 320 by 180, each frame a grey lighter than the
    /// last.
    static func movie() throws -> URL {
        let url = folder.appending(path: "Ramp-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for n in 0..<90 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer)!, Int32(20 + n * 2), CVPixelBufferGetBytesPerRow(buffer) * 180)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(n), timescale: 30))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return url
    }

    static let format = SequenceFormat(width: 640, height: 360, frameRate: .fps30)

    static func asset(_ url: URL, _ kind: ThreadModel.MediaKind, _ width: Int, _ height: Int, _ length: Rational?) throws -> ThreadModel.MediaAsset {
        ThreadModel.MediaAsset(kind: kind, name: url.lastPathComponent, storage: .copied(relativePath: url.lastPathComponent), originalPath: url.path,
                               fingerprint: try Fingerprint.of(url), info: MediaInfo(duration: length, pixelWidth: width, pixelHeight: height))
    }

    /// The project's document, changed as Twine would.
    static func edit(_ package: URL, _ change: (inout MotionModel.Project) -> Void) throws {
        let document = TwineProject.document(in: package)
        var project = try MotionModel.ProjectFormat.decode(Data(contentsOf: document))
        change(&project)
        try MotionModel.ProjectFormat.encode(project).write(to: document)
    }

    static func pixels(_ sequence: EditSequence, at time: Rational, _ media: [UUID: ExportMedia]) throws -> [UInt8] {
        let png = try #require(SequenceStill(sequence, at: time) { media[$0] }.png(longSide: 640))
        let image = try #require(CIImage(data: png))
        var bytes = [UInt8](repeating: 0, count: 640 * 360 * 4)
        CIContext().render(image, toBitmap: &bytes, rowBytes: 640 * 4, bounds: CGRect(x: 0, y: 0, width: 640, height: 360), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return bytes
    }

    /// The share of pixels that differ by more than a little.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var off = 0
        for i in stride(from: 0, to: a.count, by: 4) where (0..<3).contains(where: { abs(Int(a[i + $0]) - Int(b[i + $0])) > 24 }) { off += 1 }
        return Double(off) / Double(a.count / 4)
    }

    static func sequence(_ clip: Clip, under graphics: Clip? = nil) -> EditSequence {
        EditSequence(name: "S", format: format, videoTracks: [Track(name: "V1", clips: [clip]), Track(name: "V2", clips: graphics.map { [$0] } ?? [])])
    }

    @Test func theFootageIsALockedGuideTheClipsLength() throws {
        let file = try Self.movie(), asset = try Self.asset(file, .video, 320, 180, Rational(3))
        let package = Self.folder.appending(path: "Media/Twine/Trimmed Graphics.twine")
        let clip = Clip(mediaID: asset.id, start: Rational(5), sourceStart: Rational(1), duration: Rational(3, 2))
        try GraphicsProject.make(for: clip, of: asset, file: file, isHeard: true, in: Self.format, to: package)

        let made = try MotionModel.ProjectFormat.decode(Data(contentsOf: TwineProject.document(in: package)))
        #expect(made.composition.width == 640 && made.composition.height == 360 && made.composition.frameRate == .fps30)
        #expect(made.composition.duration == 1.5 && made.composition.background.isTransparent)
        #expect(made.layers.count == 1 && made.layers[0].isGuide && made.layers[0].isLocked && made.layers[0].size == Size2(640, 360))
        #expect(made.actions.map(\.duration) == [1.5])
        guard case .play(let play)? = made.actions.first?.spec else { throw CocoaError(.featureUnsupported) }
        #expect(play.trimStart == 1)

        // In Thread: as long as the clip, and nothing of the footage.
        let twine = try TwineProject(package)
        #expect(twine.info.duration == Rational(3, 2) && twine.footage.isEmpty)
        let buffer = try #require(TwinePainter(twine).frame(at: 0.5, width: 64, height: 36))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        #expect(CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)[18 * CVPixelBufferGetBytesPerRow(buffer) + 32 * 4 + 3] == 0)
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)

        // Never over one that is there.
        #expect(throws: (any Error).self) {
            try GraphicsProject.make(for: clip, of: asset, file: file, isHeard: true, in: Self.format, to: package)
        }
        #expect(try TwineProject(package).info.duration == Rational(3, 2))
    }

    /// Wherever the clip sits in the frame, the footage in Twine sits there
    /// too: drawn as part of the graphics, it takes the clip's place.
    @Test(arguments: 0..<4) func theFootageLiesWhereTheClipDoes(_ n: Int) throws {
        let asset = try Self.asset(Self.picture, .image, 300, 200, nil)
        var t = ClipTransform()
        if n > 0 { (t.x, t.y, t.scale, t.rotation) = (60, -35, 0.7, 25) }
        if n == 2 { t.setFlippedHorizontally(true) }
        if n == 3 {
            t.setFlippedVertically(true)
            (t.cropLeft, t.cropTop, t.cropRight, t.cropBottom) = (0.2, 0.1, 0.05, 0.3)
        }
        let clip = Clip(mediaID: asset.id, start: .zero, duration: Rational(2), transform: t)
        let package = Self.folder.appending(path: "Placed \(n).twine")
        try GraphicsProject.make(for: clip, of: asset, file: Self.picture, isHeard: false, in: Self.format, to: package)
        let graphics = Clip(mediaID: UUID(), start: .zero, duration: Rational(2))
        let media = [asset.id: ExportMedia(url: Self.picture, kind: .image, name: "Photo"),
                     graphics.mediaID: ExportMedia(url: package, kind: .twine, name: "Graphics")]
        let alone = try Self.pixels(Self.sequence(clip), at: Rational(1), media)
        // A guide changes nothing.
        #expect(try Self.difference(alone, Self.pixels(Self.sequence(clip, under: graphics), at: Rational(1), media)) == 0)
        try Self.edit(package) { $0.layers[0].isGuide = false }
        #expect(try TwineProject(package).footage == [asset.id])
        // Edges are softened differently, along a line or two of pixels:
        // the widest picture has the longest ones.
        #expect(try Self.difference(alone, Self.pixels(Self.sequence(clip, under: graphics), at: Rational(1), media)) < 0.025)
        // The clip itself is hidden: with the footage moved off in Twine,
        // nothing is left of it, and past the graphics it shows again.
        try Self.edit(package) { $0.layers[0].transform.position = Vec2(5000, 5000) }
        let gone = try Self.pixels(Self.sequence(clip, under: graphics), at: Rational(1), media)
        #expect(!gone.enumerated().contains { $0.offset % 4 != 3 && $0.element > 3 })
        var short = graphics
        short.duration = Rational(1, 2)
        #expect(try Self.difference(alone, Self.pixels(Self.sequence(clip, under: short), at: Rational(1), media)) == 0)
    }

    /// Twine cannot play backwards or at another speed, so such footage goes
    /// in as it plays in Thread.
    @Test(arguments: [(Rational(1), true), (Rational(1, 2), false), (Rational(2), true), (.zero, false)])
    func footageAtAnotherSpeedGoesInAsItPlays(_ speed: Rational, _ reversed: Bool) throws {
        let file = try Self.movie(), asset = try Self.asset(file, .video, 320, 180, Rational(3))
        var clip = Clip(mediaID: asset.id, start: .zero, sourceStart: Rational(1, 2), duration: Rational(1), speed: speed)
        clip.isReversed = reversed
        let package = Self.folder.appending(path: "Speed \(speed.seconds) \(reversed).twine")
        try GraphicsProject.make(for: clip, of: asset, file: file, isHeard: true, in: Self.format, to: package)
        try Self.edit(package) { $0.layers[0].isGuide = false }
        let graphics = Clip(mediaID: UUID(), start: .zero, duration: Rational(1))
        let media = [asset.id: ExportMedia(url: file, kind: .video, name: "Ramp"),
                     graphics.mediaID: ExportMedia(url: package, kind: .twine, name: "Graphics")]
        for time in [Rational(0), Rational(1, 3), Rational(29, 30)] {
            let middle = (180 * 640 + 320) * 4
            let here = try Int(Self.pixels(Self.sequence(clip), at: time, media)[middle])
            let there = try Int(Self.pixels(Self.sequence(clip, under: graphics), at: time, media)[middle])
            // Neighbouring frames are 2 apart, a second 60.
            #expect(abs(here - there) <= 5, "\(time.seconds): \(here) and \(there)")
        }
    }

    /// What an export writes is as bright as its footage: writing one again
    /// and again must not drift.
    @Test func anExportKeepsItsFootagesBrightness() throws {
        let file = try Self.movie(), asset = try Self.asset(file, .video, 320, 180, Rational(3))
        let clip = Clip(mediaID: asset.id, start: .zero, duration: Rational(3))
        var media = [asset.id: ExportMedia(url: file, kind: .video, name: "Ramp")]
        let out = Self.folder.appending(path: "Again.mov")
        try SequenceExporter.export(Self.sequence(clip), media: media, settings: ExportSettings(kind: .proRes, range: .zero..<Rational(3), sound: false),
                                    to: out, job: ExportJob()) { _ in }
        let middle = (180 * 640 + 320) * 4
        for time in [Rational(0), Rational(1), Rational(2)] {
            media[asset.id] = ExportMedia(url: file, kind: .video, name: "Ramp")
            let before = try Int(Self.pixels(Self.sequence(clip), at: time, media)[middle])
            media[asset.id] = ExportMedia(url: out, kind: .video, name: "Again")
            let after = try Int(Self.pixels(Self.sequence(clip), at: time, media)[middle])
            #expect(abs(before - after) <= 2, "\(time.seconds): \(before) and \(after)")
        }
    }

    @Test func aProjectSavedAgainTakesTheOldOnesPlace() throws {
        let asset = try Self.asset(Self.picture, .image, 300, 200, nil)
        let package = Self.folder.appending(path: "Live.twine")
        try GraphicsProject.make(for: Clip(mediaID: asset.id, start: .zero, duration: Rational(1)), of: asset, file: Self.picture, isHeard: false,
                                 in: Self.format, to: package)
        let frames = TwineFrames(budget: 64 << 20)
        func look() throws -> UInt8 {
            for _ in 0..<400 {
                if case .picture(let buffer) = frames.frame(package, at: 0, fitting: CGSize(width: 640, height: 360), scale: 1, atMost: 640) {
                    CVPixelBufferLockBaseAddress(buffer, .readOnly)
                    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                    return CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)[180 * CVPixelBufferGetBytesPerRow(buffer) + 320 * 4 + 3]
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            throw CocoaError(.fileReadUnknown)
        }
        #expect(try look() == 0)
        try Self.edit(package) { $0.layers[0].isGuide = false }
        // Until it is handed over, the pictures drawn stay.
        #expect(try look() == 0)
        frames.replace(package, with: try TwineProject(package))
        #expect(try look() == 255)
        #expect(frames.counted.bytes == frames.counted.kept)
    }
}
