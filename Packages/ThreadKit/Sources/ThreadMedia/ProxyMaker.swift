@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import Synchronization
import ThreadModel

/// Proxies: small copies of video files that are quick to read, for the
/// viewer only. Exports always read the originals.
///
/// A proxy is ProRes 422 Proxy, where every frame stands alone, at most
/// `ProxySize.longSide` pixels on its long side, with the original's frame times,
/// turn and colour tags, so it can stand in for the original at any moment.
/// It has no sound: sound is always read from the original.
///
/// Its name comes from the original's fingerprint, so one proxy serves every
/// project the file is in, and still does after the file moves.
public enum Proxy {
    /// Raised when proxies are made differently, so older ones are not used.
    static let version = 1

    /// 720p, the size they all were at first, is not named.
    public static func fileName(for fingerprint: MediaFingerprint, size: ProxySize = .p720) -> String {
        "\(fingerprint.sampleHash.prefix(32))-\(fingerprint.byteCount)-v\(version)\(size == .p720 ? "" : "-\(size.label)").mov"
    }

    /// Whether a proxy would be quicker than the file: any video but small
    /// ProRes, which is already what a proxy is.
    public static func helps(_ asset: MediaAsset, size: ProxySize = .p720) -> Bool {
        guard asset.kind == .video else { return false }
        let side = max(asset.info.pixelWidth ?? 0, asset.info.pixelHeight ?? 0)
        return side > size.longSide || !(asset.info.codec ?? "").hasPrefix("ap")
    }

    static func size(of original: CGSize, _ size: ProxySize = .p720) -> (width: Int, height: Int) {
        let scale = min(1, Double(size.longSide) / Double(max(original.width, original.height, 1)))
        // Even sizes, as video encoders want.
        func even(_ side: CGFloat) -> Int { max(Int((Double(side) * scale / 2).rounded()) * 2, 2) }
        return (even(original.width), even(original.height))
    }
}

public enum ProxyError: Error, Equatable {
    case cancelled
    case unreadable
    case failed(String)
}

/// One proxy being made, which can be held (while a project plays, so it
/// has the Mac's video decoder to itself) and stopped.
public final class ProxyJob: Sendable {
    private let state = Mutex((stopped: false, held: false))

    public init() {}

    public func stop() { state.withLock { $0.stopped = true } }
    public func hold(_ held: Bool) { state.withLock { $0.held = held } }

    private var isStopped: Bool { state.withLock { $0.stopped } }
    private var isHeld: Bool { state.withLock { $0.held } }

    private func wait(_ milliseconds: Int) async throws {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        if isStopped { throw ProxyError.cancelled }
    }

    /// Writes `source`'s proxy to `destination`. It is written beside it
    /// under another name and moved into place whole, so a file at
    /// `destination` is always a finished proxy. `progress` is 0 to 1.
    public func make(from source: URL, to destination: URL, size: ProxySize = .p720, progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default
        try ProjectFolders.make(destination.deletingLastPathComponent())
        let partial = destination.deletingPathExtension().appendingPathExtension("partial.mov")
        try? files.removeItem(at: partial)
        do {
            try await write(source, to: partial, size: size, progress: progress)
            if isStopped { throw ProxyError.cancelled }
            if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
            try files.moveItem(at: partial, to: destination)
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
    }

    private func write(_ source: URL, to url: URL, size: ProxySize, progress: @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, turn, timescale) = try? await track.load(.naturalSize, .preferredTransform, .naturalTimeScale),
              let duration = try? await asset.load(.duration), duration.seconds > 0,
              let reader = try? AVAssetReader(asset: asset) else { throw ProxyError.unreadable }
        let (width, height) = Proxy.size(of: natural, size)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ProxyError.unreadable }
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422Proxy, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = turn
        // The original's own clock, so every frame keeps its exact time.
        input.mediaTimeScale = timescale
        guard writer.canAdd(input) else { throw ProxyError.failed("The proxy could not be set up.") }
        writer.add(input)
        guard reader.startReading() else { throw ProxyError.unreadable }
        defer { reader.cancelReading() }
        guard writer.startWriting() else { throw ProxyError.failed(writer.error?.localizedDescription ?? "") }
        writer.startSession(atSourceTime: .zero)

        do {
            var told = 0.0
            var frames = 0
            while let sample = output.copyNextSampleBuffer() {
                if isStopped { throw ProxyError.cancelled }
                while isHeld { try await wait(100) }
                guard CMSampleBufferGetImageBuffer(sample) != nil else { continue }
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw ProxyError.failed(writer.error?.localizedDescription ?? "") }
                    try await wait(2)
                }
                guard input.append(sample) else { throw ProxyError.failed(writer.error?.localizedDescription ?? "") }
                frames += 1
                let done = min(CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration.seconds, 1)
                if done - told >= 0.01 {
                    told = done
                    progress(done)
                }
            }
            guard reader.status == .completed, frames > 0 else { throw ProxyError.unreadable }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw ProxyError.failed(writer.error?.localizedDescription ?? "") }
        progress(1)
    }
}
