@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import Testing
import ThreadModel
import UniformTypeIdentifiers
import VideoToolbox
@testable import ThreadMedia

/// Files made for the tests, in a folder of their own.
enum Samples {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "ThreadMediaTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A short movie: HEVC 10-bit tagged HLG at 23.976, or H.264 SDR at 25.
    static func movie(at url: URL, hdr: Bool, frames: Int = 12) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [AVVideoWidthKey: 320, AVVideoHeightKey: 180]
        if hdr {
            settings[AVVideoCodecKey] = AVVideoCodecType.hevc
            settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String]
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
        } else {
            settings[AVVideoCodecKey] = AVVideoCodecType.h264
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
        // Exact frame times need a timescale they divide into.
        input.mediaTimeScale = hdr ? 24000 : 25
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let frame = hdr ? CMTime(value: 1001, timescale: 24000) : CMTime(value: 1, timescale: 25)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            adaptor.append(buffer!, withPresentationTime: CMTimeMultiply(frame, multiplier: Int32(i)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    static func sound(at url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
        buffer.frameLength = 4800
        try file.write(from: buffer)
    }

    static func picture(at url: URL, width: Int = 64, height: Int = 32) throws {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 1, green: 0.5, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
    }
}

@Suite struct ProbeTests {
    @Test func readsHDRMovie() async throws {
        let folder = try Samples.folder()
        let url = folder.appending(path: "HLG.mov")
        try await Samples.movie(at: url, hdr: true)
        let (kind, info) = try await MediaProbe.info(of: url)
        #expect(kind == .video)
        #expect(info.pixelWidth == 320 && info.pixelHeight == 180)
        #expect(info.frameRate == .film)
        // The writer gives the last frame a little less than the rest (ffprobe
        // agrees: 12000 ticks of 1/24000), so this allows one frame either way.
        #expect(abs((info.duration ?? .zero).seconds - 12 * 1001 / 24000.0) < 1001 / 24000.0)
        #expect(info.codec == "hvc1")
        #expect(info.colour?.dynamicRange == .hlg)
        #expect(info.colour?.primaries == "ITU_R_2020")
        #expect(info.colour?.bitDepth == 10)
        #expect(!info.hasSound)
    }

    @Test func readsSDRMovie() async throws {
        let folder = try Samples.folder()
        let url = folder.appending(path: "SDR.mov")
        try await Samples.movie(at: url, hdr: false)
        let (kind, info) = try await MediaProbe.info(of: url)
        #expect(kind == .video)
        #expect(info.frameRate == .fps25)
        #expect(info.codec == "avc1")
        #expect(info.colour?.dynamicRange == .sdr)
        #expect(info.colour?.bitDepth == 8)
    }

    @Test func readsSound() async throws {
        let folder = try Samples.folder()
        let url = folder.appending(path: "Tone.wav")
        try Samples.sound(at: url)
        let (kind, info) = try await MediaProbe.info(of: url)
        #expect(kind == .audio)
        #expect(info.audioChannels == 2)
        #expect(info.sampleRate == 48000)
        #expect(info.pixelWidth == nil)
    }

    @Test func readsPicture() async throws {
        let folder = try Samples.folder()
        let url = folder.appending(path: "Still.png")
        try Samples.picture(at: url)
        let (kind, info) = try await MediaProbe.info(of: url)
        #expect(kind == .image)
        #expect(info.pixelWidth == 64 && info.pixelHeight == 32)
        #expect(info.duration == nil)
    }

    @Test func refusesOtherFiles() async throws {
        let folder = try Samples.folder()
        let url = folder.appending(path: "Notes.txt")
        try Data("hello".utf8).write(to: url)
        await #expect(throws: MediaProbeError.notMedia("Notes.txt")) { try await MediaProbe.info(of: url) }
    }
}

@Suite struct PlacementTests {
    @Test func copiesIntoFoldersByKind() async throws {
        let source = try Samples.folder()
        let project = try Samples.folder()
        try await Samples.movie(at: source.appending(path: "Beach.mov"), hdr: false)
        try Samples.sound(at: source.appending(path: "Waves.wav"))
        try Samples.picture(at: source.appending(path: "Sky.png"))
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))

        let result = await MediaImporter.prepare([source], existing: [], mode: .copyIntoProject, placement: placement)
        #expect(result.failed.isEmpty)
        let paths = Dictionary(uniqueKeysWithValues: result.added.map { ($0.name, $0.storage) })
        #expect(paths["Beach.mov"] == .copied(relativePath: "Media/Video/Beach.mov"))
        #expect(paths["Waves.wav"] == .copied(relativePath: "Media/Audio/Waves.wav"))
        #expect(paths["Sky.png"] == .copied(relativePath: "Media/Images/Sky.png"))
        for asset in result.added {
            #expect(placement.url(for: asset.storage) != nil)
            #expect(asset.originalPath.hasPrefix(source.resolvingSymlinksInPath().path) || asset.originalPath.hasPrefix(source.path))
        }
        // The originals are where they were.
        #expect(FileManager.default.fileExists(atPath: source.appending(path: "Beach.mov").path))
    }

    @Test func leavesFilesInPlace() async throws {
        let source = try Samples.folder()
        let project = try Samples.folder()
        let url = source.appending(path: "Sky.png")
        try Samples.picture(at: url)
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))
        let result = await MediaImporter.prepare([url], existing: [], mode: .leaveInPlace, placement: placement)
        guard case .linked(let file) = result.added.first?.storage else { Issue.record("not linked"); return }
        #expect(file.path == url.standardizedFileURL.path)
        #expect(file.bookmark != nil)
        #expect(!FileManager.default.fileExists(atPath: project.appending(path: "Media").path))
    }

    @Test func findsAMovedFileByItsBookmark() async throws {
        let source = try Samples.folder()
        let url = source.appending(path: "Sky.png")
        try Samples.picture(at: url)
        let storage = MediaPlacement.link(url)
        let moved = source.appending(path: "Sky renamed.png")
        try FileManager.default.moveItem(at: url, to: moved)
        let placement = MediaPlacement(projectFolder: source)
        #expect(placement.url(for: storage)?.lastPathComponent == "Sky renamed.png")
    }

    @Test func namesClashesAsTheFinderDoes() async throws {
        let a = try Samples.folder(), b = try Samples.folder(), project = try Samples.folder()
        try Samples.picture(at: a.appending(path: "Sky.png"), width: 64)
        try Samples.picture(at: b.appending(path: "Sky.png"), width: 80)
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))
        let first = await MediaImporter.prepare([a.appending(path: "Sky.png")], existing: [], mode: .copyIntoProject, placement: placement)
        let second = await MediaImporter.prepare([b.appending(path: "Sky.png")], existing: first.added, mode: .copyIntoProject, placement: placement)
        #expect(first.added.first?.storage == .copied(relativePath: "Media/Images/Sky.png"))
        #expect(second.added.first?.storage == .copied(relativePath: "Media/Images/Sky 2.png"))
    }

    @Test func sameFileTwiceIsImportedOnce() async throws {
        let source = try Samples.folder(), project = try Samples.folder()
        let url = source.appending(path: "Sky.png")
        try Samples.picture(at: url)
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))
        let first = await MediaImporter.prepare([url], existing: [], mode: .leaveInPlace, placement: placement)
        let again = await MediaImporter.prepare([url], existing: first.added, mode: .copyIntoProject, placement: placement)
        #expect(again.added.isEmpty)
        #expect(again.alreadyThere == ["Sky.png"])
    }

    @Test func collectsLinkedFilesWhenTurnedOn() async throws {
        let source = try Samples.folder(), project = try Samples.folder()
        try Samples.picture(at: source.appending(path: "Sky.png"))
        try Samples.sound(at: source.appending(path: "Waves.wav"))
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))
        let linked = await MediaImporter.prepare([source], existing: [], mode: .leaveInPlace, placement: placement)
        let collected = await MediaImporter.collect(linked.added, placement: placement)
        #expect(collected.failed.isEmpty)
        #expect(Set(collected.updated.map(\.storage)) == [.copied(relativePath: "Media/Images/Sky.png"), .copied(relativePath: "Media/Audio/Waves.wav")])
        #expect(Set(collected.updated.map(\.id)) == Set(linked.added.map(\.id)))
    }

    @Test func aFileAlreadyInTheProjectFolderIsNotCopied() async throws {
        let project = try Samples.folder()
        let inside = project.appending(path: "Footage/Sky.png")
        try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Samples.picture(at: inside)
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))
        let result = await MediaImporter.prepare([inside], existing: [], mode: .copyIntoProject, placement: placement)
        #expect(result.added.first?.storage == .copied(relativePath: "Footage/Sky.png"))
    }
}
