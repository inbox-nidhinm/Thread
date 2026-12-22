import AVFoundation
import AppKit
import Observation
import ThreadMedia
import ThreadModel

/// Small pictures of the media, and sound drawn as peaks, read in the
/// background once and kept while the project is open. Asking for one not
/// read yet starts reading it and returns nil; `generation` rises when any
/// arrives, so views that read it draw again.
@MainActor
@Observable
final class MediaPreviews {
    /// Raised whenever a picture or a waveform arrives.
    private(set) var generation = 0

    @ObservationIgnored private var pictures: [PictureKey: CGImage] = [:]
    @ObservationIgnored private var reading = Set<PictureKey>()
    @ObservationIgnored private var waves: [URL: Waveform] = [:]
    @ObservationIgnored private var readingWaves = Set<URL>()

    /// Where they are kept on disk, so the project opens with them ready; nil
    /// while that folder is not there. In a new one, what this project has
    /// used so far is copied there.
    @ObservationIgnored var folder: URL? {
        didSet {
            guard let folder, let oldValue, folder != oldValue, !kept.isEmpty else { return }
            let names = kept
            Task.detached(priority: .utility) { PreviewStore.carry(names, from: oldValue, to: folder) }
        }
    }
    /// The names on disk of what this project has used.
    @ObservationIgnored private var kept = Set<String>()

    private struct PictureKey: Hashable {
        let url: URL
        /// Whole seconds into the file.
        let second: Int64
    }

    /// Peaks of a file's sound, `perSecond` a second, each 0 to 1.
    struct Waveform: Sendable {
        nonisolated static let perSecond = 50
        let peaks: [Float]
    }

    /// A picture of the file at `time` (to the second before it), at most
    /// `pictureSide` pixels on its long side.
    func picture(_ url: URL, kind: MediaKind, at time: Rational = .zero) -> CGImage? {
        let key = PictureKey(url: url, second: kind == .video ? max(time.whole(Rational(1)), 0) : 0)
        if let found = pictures[key] { return found }
        guard !reading.contains(key) else { return nil }
        reading.insert(key)
        let folder = folder
        Task.detached(priority: .utility) {
            let name = PreviewStore.key(for: url).map { PreviewStore.pictureName($0, second: key.second) }
            var image = name.flatMap { name in folder.flatMap { PreviewStore.picture(name, in: $0) } }
            if image == nil {
                image = await Self.readPicture(url, kind: kind, second: key.second)
                if let image, let name, let folder { PreviewStore.keep(image, as: name, in: folder) }
            }
            await MainActor.run { [weak self, image] in
                guard let self else { return }
                reading.remove(key)
                if let image {
                    if let name { kept.insert(name) }
                    pictures[key] = image
                    generation += 1
                }
            }
        }
        return nil
    }

    func waveform(_ url: URL) -> Waveform? {
        if let found = waves[url] { return found }
        guard !readingWaves.contains(url) else { return nil }
        readingWaves.insert(url)
        let folder = folder
        Task.detached(priority: .utility) {
            let name = PreviewStore.key(for: url).map(PreviewStore.waveName)
            var wave = name.flatMap { name in folder.flatMap { PreviewStore.wave(name, in: $0) } }.map(Waveform.init)
            if wave == nil {
                wave = await Self.readWaveform(url)
                if let wave, let name, let folder { PreviewStore.keep(wave.peaks, as: name, in: folder) }
            }
            await MainActor.run { [weak self, wave] in
                guard let self else { return }
                if let wave {
                    if let name { kept.insert(name) }
                    waves[url] = wave
                    generation += 1
                }
            }
        }
        return nil
    }

    // MARK: Reading

    nonisolated private static let pictureSide: CGFloat = 320

    nonisolated private static func readPicture(_ url: URL, kind: MediaKind, second: Int64) async -> CGImage? {
        switch kind {
        case .image:
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pictureSide,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: pictureSide, height: pictureSide)
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
            return try? await generator.image(at: CMTime(value: second, timescale: 1)).image
        case .audio:
            return nil
        }
    }

    /// Reads the whole sound once, mixed to one channel, keeping the
    /// loudest sample of each fiftieth of a second.
    nonisolated private static func readWaveform(_ url: URL) async -> Waveform? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let rate = 8000.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 1,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let bucket = Int(rate) / Waveform.perSecond
        var peaks: [Float] = []
        var loudest: Float = 0
        var count = 0
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                              dataPointerOut: &pointer) == noErr, let pointer else { continue }
            let samples = length / MemoryLayout<Float>.size
            pointer.withMemoryRebound(to: Float.self, capacity: samples) { floats in
                for i in 0..<samples {
                    loudest = max(loudest, abs(floats[i]))
                    count += 1
                    if count == bucket {
                        peaks.append(min(loudest, 1))
                        loudest = 0
                        count = 0
                    }
                }
            }
        }
        if count > 0 { peaks.append(min(loudest, 1)) }
        guard reader.status == .completed else { return nil }
        return Waveform(peaks: peaks)
    }
}
