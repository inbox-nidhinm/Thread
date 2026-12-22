@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import Testing
import ThreadModel
@testable import ThreadMedia

@Suite struct ProxyTests {
    private static func asset(_ codec: String, _ w: Int, _ h: Int, kind: MediaKind = .video) -> MediaAsset {
        MediaAsset(kind: kind, name: "a", storage: .copied(relativePath: "a"), originalPath: "a",
                   fingerprint: MediaFingerprint(byteCount: 5, sampleHash: String(repeating: "ab", count: 32)),
                   info: MediaInfo(pixelWidth: w, pixelHeight: h, codec: codec))
    }

    private static func times(_ url: URL) async throws -> [CMTime] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        reader.add(output)
        reader.startReading()
        var times: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetImageBuffer(sample) != nil else { continue }
            times.append(CMSampleBufferGetPresentationTimeStamp(sample))
        }
        return times.sorted { $0 < $1 }
    }

    @Test func whichFilesItHelps() {
        #expect(Proxy.helps(Self.asset("apch", 3840, 2160)))
        #expect(Proxy.helps(Self.asset("avc1", 640, 360)))
        #expect(!Proxy.helps(Self.asset("apco", 1280, 720)))
        #expect(!Proxy.helps(Self.asset("jpeg", 4000, 3000, kind: .image)))
        #expect(Proxy.size(of: CGSize(width: 3840, height: 2160)) == (1280, 720))
        #expect(Proxy.size(of: CGSize(width: 2160, height: 3840)) == (720, 1280))
        #expect(Proxy.size(of: CGSize(width: 320, height: 180)) == (320, 180))
    }

    @Test(arguments: [false, true]) func standsInForTheOriginal(hdr: Bool) async throws {
        let folder = try Samples.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.mov"), proxy = folder.appending(path: "Proxies/p.mov")
        try await Samples.movie(at: source, hdr: hdr, frames: 30)
        try await ProxyJob().make(from: source, to: proxy) { _ in }
        // Every frame at its exact time.
        #expect(try await Self.times(proxy) == Self.times(source))
        let original = try await MediaProbe.info(of: source).1, made = try await MediaProbe.info(of: proxy).1
        #expect(made.codec == "apco")
        #expect(made.duration == original.duration)
        #expect(made.frameRate == original.frameRate)
        #expect(made.colour?.primaries == original.colour?.primaries)
        #expect(made.colour?.transfer == original.colour?.transfer)
        #expect(made.colour?.matrix == original.colour?.matrix)
        // Nothing half made is left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: proxy.deletingLastPathComponent().path) == ["p.mov"])
    }

    @Test func stoppingLeavesNothing() async throws {
        let folder = try Samples.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "a.mov"), proxy = folder.appending(path: "Proxies/p.mov")
        try await Samples.movie(at: source, hdr: false)
        let job = ProxyJob()
        job.stop()
        await #expect(throws: ProxyError.cancelled) { try await job.make(from: source, to: proxy) { _ in } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: proxy.deletingLastPathComponent().path).isEmpty)
    }
}
