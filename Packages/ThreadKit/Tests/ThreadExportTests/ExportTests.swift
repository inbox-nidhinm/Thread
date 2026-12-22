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

    @Test func shareIsH264InSDRWithSound() async throws {
        let url = try export(ExportSettings(kind: .share, range: .zero..<Rational(2)))
        let f = try await facts(url)
        #expect(abs(f.duration - 2) < 0.05)
        #expect(f.size == CGSize(width: 1920, height: 1080))
        #expect(f.codec == kCMVideoCodecType_H264)
        #expect(f.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String))
        #expect(f.sound)
    }

    @Test func bestKeepsHLG() async throws {
        let url = try export(ExportSettings(kind: .best, range: .zero..<Rational(1)), sequence(.hlg))
        let f = try await facts(url)
        #expect(f.codec == kCMVideoCodecType_HEVC)
        #expect(f.transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String))
    }

    @Test func editIsProResAndKeepsPQ() async throws {
        let url = try export(ExportSettings(kind: .edit, range: .zero..<Rational(1)), sequence(.pq))
        let f = try await facts(url)
        #expect(f.codec == kCMVideoCodecType_AppleProRes422HQ)
        #expect(f.transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String))
        #expect(f.sound)
    }

    @Test func shareFromHDRIsSDR() async throws {
        let url = try export(ExportSettings(kind: .share, range: .zero..<Rational(1)), sequence(.hlg))
        #expect(try await facts(url).transfer == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String))
    }

    @Test func aStretchAndASmallerSize() async throws {
        let url = try export(ExportSettings(kind: .share, size: .hd720, range: Rational(1, 2)..<Rational(3, 2), sound: false))
        let f = try await facts(url)
        #expect(abs(f.duration - 1) < 0.05)
        #expect(f.size == CGSize(width: 1280, height: 720))
        #expect(!f.sound)
    }

    @Test func thePictureIsTheClip() async throws {
        let url = try export(ExportSettings(kind: .share, range: .zero..<Rational(1), sound: false))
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
}
