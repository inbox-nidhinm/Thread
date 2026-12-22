import AVFoundation
import CoreImage
import Foundation
import MotionEditing
import MotionModel
import Synchronization
import Testing
@testable import ThreadExport
@testable import ThreadMedia
@testable import ThreadModel
@testable import ThreadPlayback
@testable import ThreadTwine

/// A Twine project on Thread's timeline: read, placed, drawn see-through and
/// in Twine's own colours, in the viewer's frames and in exports.
///
/// The project is 400 by 200, 2 seconds at 30 fps: its left half is black at
/// 50%, and from 1 second its right half is white. Nothing else is drawn.
@Suite(.serialized) struct TwineTests {
    static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "thread-twine-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func box(_ x: Double, _ colour: RGBA) -> Layer {
        Layer(name: "Box", content: .shape(ShapeContent(geometry: .rectangle(cornerRadii: .zero), fills: [Fill(paint: .color(colour))])),
              size: Size2(200, 200), position: Vec2(x, 100))
    }

    static func write(_ project: MotionModel.Project, _ name: String) -> URL {
        let url = folder.appending(path: name)
        try! FileManager.default.createDirectory(at: url.appending(path: "media"), withIntermediateDirectories: true)
        try! MotionModel.ProjectFormat.encode(project).write(to: TwineProject.document(in: url))
        return url
    }

    static let twine: URL = {
        let white = box(300, RGBA(1, 1, 1, 1))
        let show = Action(target: white.id, start: 1, duration: 0, spec: .opacity(OpacityAction(initial: 0, end: 1)))
        return write(MotionModel.Project(
            composition: Composition(width: 400, height: 200, frameRate: .fps30, duration: 2, background: Background(isTransparent: true)),
            layers: [box(100, RGBA(0, 0, 0, 0.5)), white], actions: [show]), "Title.twine")
    }()

    /// A white picture to lay it over.
    static let white: URL = {
        let url = folder.appending(path: "white.png")
        try! CIContext().writePNGRepresentation(of: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200)),
                                                to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return url
    }()

    /// Blue, green, red and see-through at a point counted from the top left.
    func pixel(_ buffer: CVPixelBuffer, _ x: Int, _ y: Int) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let at = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
        return (0..<4).map { base[at + $0] }
    }

    @Test func importedWithItsFacts() async throws {
        let placement = MediaPlacement(projectFolder: Self.folder)
        #expect(MediaProbe.kind(of: Self.twine) == .twine)
        // Copying media leaves a Twine project where it is.
        let result = await MediaImporter.prepare([Self.twine], existing: [], mode: .copyIntoProject, placement: placement)
        let asset = try #require(result.added.first)
        #expect(asset.kind == .twine && !asset.storage.isCopied)
        #expect(asset.info.duration == Rational(2) && asset.info.pixelWidth == 400 && asset.info.pixelHeight == 200)
        #expect(asset.info.frameRate == ThreadModel.FrameRate.fps30 && !asset.info.hasSound)
        #expect(placement.url(for: asset.storage) != nil)

        // A folder holding one brings in the project, not what is inside it.
        let all = await MediaImporter.prepare([Self.folder], existing: [], mode: .leaveInPlace, placement: placement)
        #expect(all.added.filter { $0.originalPath.contains("Title.twine") }.map(\.kind) == [.twine])

        // Saved again in Twine, it is still the same one.
        var changed = asset
        changed.fingerprint = MediaFingerprint(byteCount: 1, sampleHash: "before")
        let again = await MediaImporter.prepare([Self.twine], existing: [changed], mode: .leaveInPlace, placement: placement)
        #expect(again.added.isEmpty && again.alreadyThere == ["Title.twine"])
    }

    @Test func oneThatCannotBeReadSaysWhy() async throws {
        let bad = Self.folder.appending(path: "Bad"), url = bad.appending(path: "Newer.twine")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(#"{"formatVersion":9999,"project":{}}"#.utf8).write(to: TwineProject.document(in: url))
        #expect(throws: TwineProjectError.newer) { try TwineProject(url) }
        #expect(throws: TwineProjectError.unreadable) { try TwineProject(bad.appending(path: "Gone.twine")) }
        try FileManager.default.removeItem(at: bad)
    }

    @Test func filesWithOneAreTheNewFormat() throws {
        var project = ThreadModel.Project()
        #expect(String(decoding: try ThreadModel.ProjectFormat.encode(project), as: UTF8.self).contains("\"formatVersion\":1"))
        project.media = [ThreadModel.MediaAsset(kind: .twine, name: "T", storage: .copied(relativePath: "T.twine"), originalPath: "/T.twine",
                                                fingerprint: MediaFingerprint(byteCount: 1, sampleHash: ""), info: MediaInfo())]
        let data = try ThreadModel.ProjectFormat.encode(project)
        #expect(String(decoding: data, as: UTF8.self).contains("\"formatVersion\":2"))
        #expect(try ThreadModel.ProjectFormat.decode(data) == project)
        // With comments too, it is the format that holds both.
        project.sequences[0].comments = [ThreadModel.Comment(text: "Later", time: .zero, point: .init(0.5, 0.5))]
        let both = try ThreadModel.ProjectFormat.encode(project)
        #expect(String(decoding: both, as: UTF8.self).contains("\"formatVersion\":3"))
        #expect(try ThreadModel.ProjectFormat.decode(both) == project)
    }

    @Test func drawnSeeThroughAtAnySizeAndMoment() throws {
        let painter = TwinePainter(try TwineProject(Self.twine))
        func clear(_ time: Double) throws -> UInt8 {
            let buffer = try #require(painter.frame(at: time, width: 400, height: 200))
            return pixel(buffer, 300, 100)[3]
        }
        let early = try #require(painter.frame(at: 0.5, width: 400, height: 200))
        #expect(pixel(early, 100, 100) == [0, 0, 0, 128])
        #expect(pixel(early, 300, 100) == [0, 0, 0, 0])
        let large = try #require(painter.frame(at: 1.5, width: 1600, height: 800))
        #expect(pixel(large, 1200, 400) == [255, 255, 255, 255])
        // The white comes on its own frame, and the last frame holds.
        #expect(try clear(29.0 / 30) == 0)
        #expect(try clear(Rational(1001, 1001).seconds - 1e-9) == 255)
        #expect(try clear(99) == 255)
    }

    @Test func sizedToTheClipNotTheProject() {
        let size = CGSize(width: 1920, height: 1080), uhd = CGSize(width: 3840, height: 2160)
        #expect(TwinePainter.pixels(of: size, fitting: uhd, scale: 1) == (3840, 2160))
        #expect(TwinePainter.pixels(of: size, fitting: uhd, scale: 0.5) == (1920, 1080))
        #expect(TwinePainter.pixels(of: size, fitting: uhd, scale: 10).width == 4096)
        #expect(TwinePainter.pixels(of: size, fitting: uhd, scale: 1, atMost: 1920) == (1920, 1080))
    }

    /// Half-clear black over white is 128 in Twine; light added up would
    /// make it 188. Bright HDR below, where nothing is drawn, is untouched.
    @Test func laidOverFootageAsTwineWould() throws {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let context = CIContext(options: [.workingColorSpace: linear, .workingFormat: CIFormat.RGBAh])
        let frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        let buffer = try #require(TwinePainter(try TwineProject(Self.twine)).frame(at: 0, width: 400, height: 200))
        func value(_ below: Double, _ x: CGFloat, in space: CGColorSpace) -> Float {
            let ground = CIImage(color: CIColor(red: below, green: below, blue: below, colorSpace: linear)!).cropped(to: frame)
            var read = [Float](repeating: 0, count: 4)
            context.render(Compositor.lay(CIImage(cvPixelBuffer: buffer), over: ground, asTwine: true), toBitmap: &read, rowBytes: 16,
                           bounds: CGRect(x: x, y: 100, width: 1, height: 1), format: .RGBAf, colorSpace: space)
            return read[0]
        }
        #expect(abs(value(1, 100, in: CGColorSpace(name: CGColorSpace.sRGB)!) - 127.0 / 255) < 0.006)
        #expect(abs(value(4.5, 300, in: linear) - 4.5) < 0.02)
    }

    /// The whole road: a still, and a ProRes movie read back.
    @Test func exportedOverAPicture() async throws {
        let under = UUID(), over = UUID()
        let media = [under: ExportMedia(url: Self.white, kind: .image, name: "white.png"),
                     over: ExportMedia(url: Self.twine, kind: .twine, name: "Title.twine")]
        let sequence = EditSequence(name: "S", format: SequenceFormat(width: 800, height: 400, frameRate: .fps25),
                                    videoTracks: [Track(name: "V1", clips: [Clip(mediaID: under, start: .zero, duration: Rational(2))]),
                                                  Track(name: "V2", clips: [Clip(mediaID: over, start: .zero, duration: Rational(2))])])
        let still = SequenceStill(sequence, at: Rational(1, 2)) { media[$0] }
        let png = try #require(still.png(longSide: 800))
        let drawn = try #require(CIImage(data: png))
        #expect((127...129).contains(grey(drawn, 200)))

        let url = Self.folder.appending(path: "out.mov")
        try SequenceExporter.export(sequence, media: media, settings: ExportSettings(kind: .proRes, range: .zero..<Rational(2), sound: false),
                                    to: url, job: ExportJob()) { _ in }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let image = CIImage(cgImage: try await generator.image(at: CMTime(value: 12, timescale: 25)).image)
        // Read back as a plain grey picture of 127 is: the movie's own colour
        // conversion moves it by a few, whatever drew it.
        let flat = Self.folder.appending(path: "grey.png")
        try CIContext().writePNGRepresentation(of: CIImage(color: CIColor(red: 127.0 / 255, green: 127.0 / 255, blue: 127.0 / 255))
            .cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200)), to: flat, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let plain = Self.folder.appending(path: "plain.mov"), id = UUID()
        let one = EditSequence(name: "G", format: sequence.format, videoTracks: [Track(name: "V1", clips: [Clip(mediaID: id, start: .zero, duration: Rational(1))])])
        try SequenceExporter.export(one, media: [id: ExportMedia(url: flat, kind: .image, name: "grey.png")],
                                    settings: ExportSettings(kind: .proRes, range: .zero..<Rational(1), sound: false), to: plain, job: ExportJob()) { _ in }
        let same = CIImage(cgImage: try await AVAssetImageGenerator(asset: AVURLAsset(url: plain)).image(at: CMTime(value: 12, timescale: 25)).image)
        #expect(abs(grey(image, 200) - grey(same, 200)) <= 1, "\(grey(image, 200)) and \(grey(same, 200))")
        #expect((250...255).contains(grey(image, 600)))

        // One that cannot be read stops the export and is named.
        var gone = media
        gone[over] = ExportMedia(url: Self.folder.appending(path: "Gone.twine"), kind: .twine, name: "Gone.twine")
        #expect(throws: ExportError.missing("Gone.twine")) {
            try SequenceExporter.export(sequence, media: gone, settings: ExportSettings(kind: .proRes, range: .zero..<Rational(1)),
                                        to: url, job: ExportJob()) { _ in }
        }
    }

    private func grey(_ image: CIImage, _ x: CGFloat) -> Int {
        var p = [UInt8](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: x, y: 200, width: 1, height: 1), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return Int(p[0])
    }

    /// The viewer's frames: nothing at first, then drawn; the moments ahead
    /// are drawn unasked, and one a little late stands in while playing.
    @Test func framesArriveAndAreDrawnAhead() async throws {
        let frames = TwineFrames(), size = CGSize(width: 400, height: 200)
        func ask(_ s: Double, ahead: [Double] = []) -> TwineFrames.Found {
            frames.frame(Self.twine, at: s, ahead: ahead, fitting: size, scale: 1, atMost: 1920)
        }
        func wait(_ s: Double, ahead: [Double] = []) async throws -> CVPixelBuffer {
            for _ in 0..<500 {
                if case .picture(let found) = ask(s, ahead: ahead) { return found }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw TwineProjectError.unreadable
        }
        guard case .coming = ask(0) else { return #expect(Bool(false)) }
        let shown = try await wait(1.5)
        #expect(pixel(shown, CVPixelBufferGetWidth(shown) * 3 / 4, 100)[3] == 255)
        _ = try await wait(0, ahead: [0.04, 0.08])
        try await Task.sleep(for: .milliseconds(300))
        guard case .picture = ask(0.08) else { return #expect(Bool(false), "drawn ahead") }
        guard case .rough = ask(0.2, ahead: [0.24]) else { return #expect(Bool(false), "a late one stands in") }
        guard case .coming = ask(0.6) else { return #expect(Bool(false), "standing still, only the moment itself") }

        let missing = Self.folder.appending(path: "Missing.twine")
        for _ in 0..<200 {
            if case TwineFrames.Found.none = frames.frame(missing, at: 0, fitting: size, scale: 1, atMost: 1920) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(Bool(false), "an unreadable project is not waited for")
    }

    /// Asked for over and over while they are drawn, as playing does, each
    /// is counted once: counted twice, the memory they may take looked full
    /// after a few seconds and every picture was let go as it was drawn.
    @Test func playingLongNeverFillsTheCount() async throws {
        let frames = TwineFrames(budget: 40 << 20), size = CGSize(width: 1600, height: 800)
        for i in 0..<400 {
            let now = Double(i / 4) / 60
            _ = frames.frame(Self.twine, at: now, ahead: (1...6).map { now + Double($0) / 60 }, fitting: size, scale: 1, atMost: 1920)
            frames.prefetch(Self.twine, at: (0..<6).map { now + Double($0) / 60 }, fitting: size, scale: 1, atMost: 1920)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await Task.sleep(for: .milliseconds(300))
        let (bytes, kept) = frames.counted
        #expect(bytes == kept && bytes > 0 && bytes <= 40 << 20)
        guard case .picture = frames.frame(Self.twine, at: 99.0 / 60, fitting: size, scale: 1, atMost: 1920) else {
            return #expect(Bool(false), "the last one is still there")
        }
    }
}
