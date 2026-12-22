import AVFoundation
import CoreImage
import Foundation
import Testing
import ThreadModel
@testable import ThreadExport
@testable import ThreadPlayback

/// Real movies written and read back: kinds, HDR tags, ranges, sizes,
/// sound, the picture itself, and stopping.
@Suite(.serialized) struct ExportTests {
    static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appending(path: "thread-export-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// A 2 second 640 by 360 clip, all red, at 25 fps.
    static let redClip: URL = {
        let url = folder.appending(path: "red.mov")
        let writer = try! AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640,
            kCVPixelBufferHeightKey as String: 360])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for n in 0..<50 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            for i in 0..<(CVPixelBufferGetBytesPerRow(buffer!) * 360 / 4) {
                base[i * 4] = 0; base[i * 4 + 1] = 0; base[i * 4 + 2] = 255; base[i * 4 + 3] = 255
            }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(n), timescale: 25))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return url
    }()

    static let tone: URL = {
        let url = folder.appending(path: "tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try! AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96000)!
        buffer.frameLength = 96000
        for i in 0..<96000 { buffer.floatChannelData![0][i] = 0.3 * sin(Float(i) * 2 * .pi * 440 / 48000) }
        try! file.write(from: buffer)
        return url
    }()

    let video = UUID(), sound = UUID()

    func sequence(_ range: DynamicRange = .sdr) -> EditSequence {
        let link = UUID()
        return EditSequence(name: "S", format: SequenceFormat(width: 1920, height: 1080, frameRate: .fps25, dynamicRange: range),
                            videoTracks: [Track(name: "V1", clips: [Clip(mediaID: video, start: .zero, duration: Rational(2), linkID: link)])],
                            audioTracks: [Track(name: "A1", clips: [Clip(mediaID: sound, start: .zero, duration: Rational(2), linkID: link)])])
    }

    var media: [UUID: ExportMedia] {
        [video: ExportMedia(url: Self.redClip, kind: .video, name: "red.mov"),
         sound: ExportMedia(url: Self.tone, kind: .audio, name: "tone.wav")]
    }

    func export(_ settings: ExportSettings, _ seq: EditSequence? = nil, job: ExportJob = ExportJob()) throws -> URL {
        let url = Self.folder.appending(path: "\(UUID().uuidString).\(settings.kind.fileExtension)")
        try SequenceExporter.export(seq ?? sequence(), media: media, settings: settings, to: url, job: job) { _ in }
        return url
    }

    /// The home screen's picture: the frame itself, small, and none when its
    /// file is gone. An edit elsewhere leaves what it shows the same.
    @Test func aStillIsTheFrame() throws {
        let seq = sequence(), all = media
        let still = SequenceStill(seq, at: Rational(1)) { all[$0] }
        let png = try #require(still.png(longSide: 640))
        let image = try #require(CIImage(data: png))
        #expect(image.extent.size == CGSize(width: 640, height: 360))
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 320, y: 180, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        #expect(pixel[0] > 220 && pixel[1] < 40 && pixel[2] < 40)

        #expect(SequenceStill(seq, at: Rational(1)) { _ in nil }.png(longSide: 640) == nil)

        var later = seq
        later.videoTracks[0].clips.append(Clip(mediaID: video, start: Rational(5), duration: Rational(1)))
        #expect(SequenceStill(later, at: Rational(1)) { all[$0] }.content == still.content)
        later.videoTracks[0].clips[0].transform.scale = 0.5
        #expect(SequenceStill(later, at: Rational(1)) { all[$0] }.content != still.content)
    }

    func facts(_ url: URL) async throws -> (duration: Double, size: CGSize, codec: FourCharCode, transfer: String?, sound: Bool) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        let description = try #require(try await track.load(.formatDescriptions).first)
        let transfer = CMFormatDescriptionGetExtension(description, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        let sound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        return (duration, size, CMFormatDescriptionGetMediaSubType(description), transfer, sound)
    }

    @Test func h264IsSDRWithSound() async throws {
        let url = try export(ExportSettings(kind: .h264, range: .zero..<Rational(2)))
        let f = try await facts(url)
        #expect(abs(f.duration - 2) < 0.05)
        #expect(f.size == CGSize(width: 1920, height: 1080))
        #expect(f.codec == kCMVideoCodecType_H264)
        #expect(f.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String))
        #expect(f.sound)
    }

    @Test func hevcKeepsHLG() async throws {
        let url = try export(ExportSettings(kind: .hevc, range: .zero..<Rational(1)), sequence(.hlg))
        let f = try await facts(url)
        #expect(f.codec == kCMVideoCodecType_HEVC)
        #expect(f.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String))
    }

    @Test func proResKeepsPQ() async throws {
        let url = try export(ExportSettings(kind: .proRes, range: .zero..<Rational(1)), sequence(.pq))
        let f = try await facts(url)
        #expect(f.codec == kCMVideoCodecType_AppleProRes422HQ)
        #expect(f.transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String))
        #expect(f.sound)
    }

    @Test func h264FromHDRIsSDR() async throws {
        let url = try export(ExportSettings(kind: .h264, range: .zero..<Rational(1)), sequence(.hlg))
        #expect(try await facts(url).transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String))
    }

    @Test func aStretchAndASmallerSize() async throws {
        let url = try export(ExportSettings(kind: .h264, size: .hd720, range: Rational(1, 2)..<Rational(3, 2), sound: false))
        let f = try await facts(url)
        #expect(abs(f.duration - 1) < 0.05)
        #expect(f.size == CGSize(width: 1280, height: 720))
        #expect(!f.sound)
    }

    @Test func thePictureIsTheClip() async throws {
        let url = try export(ExportSettings(kind: .h264, range: .zero..<Rational(1), sound: false))
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let image = try await generator.image(at: CMTime(value: 12, timescale: 25)).image
        // The red clip fills the frame (16:9 in 16:9): the middle is red.
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image.cropping(to: CGRect(x: 960, y: 540, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = context.data!.assumingMemoryBound(to: UInt8.self)
        #expect(pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60)
    }

    /// Long enough for the writer to want picture and sound in turn.
    @Test func aLongerExportWithSoundFinishes() async throws {
        let link = UUID()
        var clips: [Clip] = [], sounds: [Clip] = []
        for i in 0..<6 {
            clips.append(Clip(mediaID: video, start: Rational(Int64(i * 2)), duration: Rational(2), linkID: i == 0 ? link : nil))
            sounds.append(Clip(mediaID: sound, start: Rational(Int64(i * 2)), duration: Rational(2)))
        }
        let seq = EditSequence(name: "S", format: SequenceFormat(width: 1280, height: 720, frameRate: .fps25),
                               videoTracks: [Track(name: "V1", clips: clips)], audioTracks: [Track(name: "A1", clips: sounds)])
        for kind in ExportSettings.Kind.allCases {
            let url = try export(ExportSettings(kind: kind, range: .zero..<Rational(12)), seq)
            let f = try await facts(url)
            #expect(abs(f.duration - 12) < 0.05)
            #expect(f.sound)
        }
    }

    @Test func stoppingLeavesNoFile() throws {
        let job = ExportJob()
        job.cancel()
        let url = Self.folder.appending(path: "stopped.mp4")
        #expect(throws: ExportError.cancelled) {
            try SequenceExporter.export(sequence(), media: media, settings: ExportSettings(range: .zero..<Rational(2)), to: url, job: job) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aMissingFileIsRefused() throws {
        let url = Self.folder.appending(path: "missing.mp4")
        #expect(throws: ExportError.self) {
            try SequenceExporter.export(sequence(), media: [:], settings: ExportSettings(range: .zero..<Rational(2)), to: url,
                                        job: ExportJob()) { _ in }
        }
    }

    // MARK: Speed, reversing, freeze frames and transitions

    /// A 2 second clip, red for its first second and blue for its second.
    static let redThenBlue: URL = colourClip("red-blue") { $0 < 25 ? (255, 0, 0) : (0, 0, 255) }
    static let greenClip: URL = colourClip("green") { _ in (0, 255, 0) }

    static func colourClip(_ name: String, _ colour: (Int) -> (UInt8, UInt8, UInt8)) -> URL {
        let url = folder.appending(path: "\(name).mov")
        let writer = try! AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320,
            kCVPixelBufferHeightKey as String: 180])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for n in 0..<50 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            let (r, g, b) = colour(n)
            for i in 0..<(CVPixelBufferGetBytesPerRow(buffer!) * 180 / 4) {
                base[i * 4] = b; base[i * 4 + 1] = g; base[i * 4 + 2] = r; base[i * 4 + 3] = 255
            }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(n), timescale: 25))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        return url
    }

    let ramp = UUID(), green = UUID()

    func colours(_ clips: [Clip], at frames: [Int], seconds: Int64 = 2) async throws -> [(Int, Int, Int)] {
        let seq = EditSequence(name: "S", format: SequenceFormat(width: 320, height: 180, frameRate: .fps25),
                               videoTracks: [Track(name: "V1", clips: clips)], audioTracks: [])
        let url = Self.folder.appending(path: "\(UUID().uuidString).mov")
        let media = [ramp: ExportMedia(url: Self.redThenBlue, kind: .video, name: "rb"),
                     green: ExportMedia(url: Self.greenClip, kind: .video, name: "g")]
        try SequenceExporter.export(seq, media: media, settings: ExportSettings(kind: .proRes, range: .zero..<seq.duration, sound: false),
                                    to: url, job: ExportJob()) { _ in }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var found: [(Int, Int, Int)] = []
        for f in frames {
            let image = try await generator.image(at: CMTime(value: Int64(f), timescale: 25)).image
            let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image.cropping(to: CGRect(x: 160, y: 90, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = context.data!.assumingMemoryBound(to: UInt8.self)
            found.append((Int(p[0]), Int(p[1]), Int(p[2])))
        }
        return found
    }

    func isRed(_ c: (Int, Int, Int)) -> Bool { c.0 > 180 && c.2 < 80 }
    func isBlue(_ c: (Int, Int, Int)) -> Bool { c.2 > 180 && c.0 < 80 }
    /// ProRes keeps colour close, not exact: pure green comes back with
    /// some red.
    func isGreen(_ c: (Int, Int, Int)) -> Bool { c.1 > 200 && c.1 - c.0 > 100 && c.2 < 80 }

    @Test func reversedStartsWithTheEnd() async throws {
        let clip = Clip(mediaID: ramp, start: .zero, duration: Rational(2), isReversed: true)
        let c = try await colours([clip], at: [2, 47])
        #expect(isBlue(c[0]))
        #expect(isRed(c[1]))
    }

    @Test func doubleSpeedReachesTheBlueSooner() async throws {
        let clip = Clip(mediaID: ramp, start: .zero, duration: Rational(1), speed: Rational(2))
        let c = try await colours([clip], at: [5, 18])
        #expect(isRed(c[0]))
        #expect(isBlue(c[1]))
    }

    @Test func aFreezeFrameHolds() async throws {
        let clip = Clip(mediaID: ramp, start: .zero, sourceStart: Rational(3, 2), duration: Rational(2), speed: .zero)
        let c = try await colours([clip], at: [0, 49])
        #expect(isBlue(c[0]) && isBlue(c[1]))
    }

    @Test func aCrossDissolveMixesTheTwo() async throws {
        // Red-then-blue's first second, then green, dissolving over 1 s
        // centred on the cut at 1 s.
        let a = Clip(mediaID: ramp, start: .zero, duration: Rational(1))
        let b = Clip(mediaID: green, start: Rational(1), duration: Rational(1), transitionIn: Transition())
        let c = try await colours([a, b], at: [5, 25, 45])
        #expect(isRed(c[0]))
        // Half way: the outgoing clip runs on into its blue footage past
        // the cut, mixed with green.
        #expect(c[1].1 > 120 && c[1].2 > 120 && c[1].0 < 120)
        #expect(isGreen(c[2]))
    }

    @Test func aDipAndAWipe() async throws {
        let a = Clip(mediaID: green, start: .zero, duration: Rational(1),
                     transitionOut: Transition(kind: .dipToColour, duration: Rational(1), colour: "#FFFFFF"))
        let c = try await colours([a], at: [24])
        #expect(c[0].0 > 200 && c[0].2 > 200)
        let b = Clip(mediaID: ramp, start: .zero, duration: Rational(1))
        let w = Clip(mediaID: green, start: Rational(1), duration: Rational(1), transitionIn: Transition(kind: .wipe, direction: .right))
        // Half way through a wipe to the right, the middle is just at the
        // edge: one side of it green, the other not.
        let d = try await colours([b, w], at: [20])
        #expect(isRed(d[0]) || isGreen(d[0]))
    }
}
