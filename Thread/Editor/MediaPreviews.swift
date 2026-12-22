import AVFoundation
import AppKit
import Observation
import Synchronization
import ThreadMedia
import ThreadModel
import ThreadTwine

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
        /// How often the file has changed since the project was opened: a
        /// picture still being read as it changes is not taken for the new
        /// one's.
        let version: Int
    }
    @ObservationIgnored private var versions: [URL: Int] = [:]

    /// Peaks of a file's sound, `perSecond` a second, each 0 to 1.
    struct Waveform: Sendable {
        nonisolated static let perSecond = 50
        let peaks: [Float]
    }

    /// A picture of the file at `time` (to the second before it), at most
    /// `pictureSide` pixels on its long side.
    func picture(_ url: URL, kind: MediaKind, at time: Rational = .zero) -> CGImage? {
        let key = PictureKey(url: url, second: kind == .video || kind == .twine ? max(time.whole(Rational(1)), 0) : 0,
                             version: versions[url] ?? 0)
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
                if let image, key.version == versions[key.url] ?? 0 {
                    if let name { kept.insert(name) }
                    pictures[key] = image
                    generation += 1
                }
            }
        }
        return nil
    }

    /// These files changed: their pictures are made again.
    func forget(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        for url in urls {
            versions[url, default: 0] += 1
            pictures = pictures.filter { $0.key.url != url }
            scrubs[url] = nil
        }
        Self.painters.forget(urls)
        generation += 1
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

    // MARK: Scrubbing a thumbnail

    /// How many moments of a video the pointer passes over across its
    /// thumbnail, whatever its length: about one every two points.
    static let scrubSteps = 48
    /// Videos whose scrub pictures are kept, the latest pointed at.
    private static let scrubsKept = 6

    /// Raised as a picture for scrubbing arrives, apart from `generation`
    /// so only the thumbnail under the pointer is drawn again.
    private(set) var scrubGeneration = 0
    @ObservationIgnored private var scrubs: [URL: [Int: CGImage]] = [:]
    /// Videos pointed at, the latest last.
    @ObservationIgnored private var scrubbed: [URL] = []
    @ObservationIgnored private var scrubbing: (url: URL, wanted: Int, task: Task<Void, Never>)?

    /// The video's picture nearest `step` of `scrubSteps` that is read yet.
    func scrubPicture(_ url: URL, step: Int) -> CGImage? {
        guard let pictures = scrubs[url] else { return nil }
        return pictures[step] ?? pictures.min { abs($0.key - step) < abs($1.key - step) }?.value
    }

    /// The pointer is at `step` of the video, `length` seconds long: that
    /// picture is read next, and while the pointer stays on the thumbnail
    /// the rest follow, one at a time, the furthest from any read first, so
    /// the whole video is soon there roughly and then finely.
    func scrub(_ url: URL, step: Int, length: Double) {
        if scrubbing?.url == url {
            scrubbing?.wanted = step
            return
        }
        endScrub()
        scrubbed.removeAll { $0 == url }
        scrubbed.append(url)
        if scrubbed.count > Self.scrubsKept { scrubs[scrubbed.removeFirst()] = nil }
        // Close enough to land on the right step, loose enough to be quick.
        let reader = ScrubReader(url, slack: length / Double(Self.scrubSteps) / 2)
        let task = Task { [weak self] in
            var failed = Set<Int>()
            while !Task.isCancelled, let next = self?.nextScrub(url, except: failed) {
                let image = await reader.image(at: length * (Double(next) + 0.5) / Double(Self.scrubSteps))
                guard !Task.isCancelled, let self else { return }
                if let image {
                    scrubs[url, default: [:]][next] = image
                    scrubGeneration += 1
                } else {
                    failed.insert(next)
                }
            }
        }
        scrubbing = (url, step, task)
    }

    /// The pointer left the thumbnail: what is read is kept for next time.
    func endScrub(_ url: URL? = nil) {
        guard let now = scrubbing, url == nil || now.url == url else { return }
        now.task.cancel()
        scrubbing = nil
    }

    private func nextScrub(_ url: URL, except failed: Set<Int>) -> Int? {
        guard let scrubbing, scrubbing.url == url else { return nil }
        let read = scrubs[url] ?? [:]
        let left = (0..<Self.scrubSteps).filter { read[$0] == nil && !failed.contains($0) }
        if left.contains(scrubbing.wanted) { return scrubbing.wanted }
        return left.max { a, b in
            func gap(_ s: Int) -> Int { read.keys.map { abs($0 - s) }.min() ?? 0 }
            return gap(a) < gap(b)
        }
    }

    /// One video's pictures, read off the main thread. Only its own scrub
    /// asks it, one picture after another.
    nonisolated private final class ScrubReader: Sendable {
        nonisolated(unsafe) private let generator: AVAssetImageGenerator
        private let url: URL

        init(_ url: URL, slack: Double) {
            self.url = url
            generator = MediaPreviews.generator(url)
            generator.requestedTimeToleranceBefore = CMTime(seconds: slack, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: slack, preferredTimescale: 600)
        }

        @concurrent func image(at seconds: Double) async -> CGImage? {
            if TwineProject.isProject(url) { return await MediaPreviews.painters.image(url, at: seconds, side: Int(MediaPreviews.pictureSide)) }
            return try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        }
    }

    // MARK: Reading

    nonisolated private static let pictureSide: CGFloat = 320

    /// The Twine projects pictures were last made of, kept open: a
    /// filmstrip asks for many, and opening one takes longer than drawing it.
    nonisolated private static let painters = Painters()

    nonisolated private final class Painters: Sendable {
        private let open = Mutex<[(url: URL, saved: Date?, painter: TwinePainter)]>([])
        /// Drawn one at a time on a queue of their own, never on the threads
        /// tasks share: opening a video inside a project waits for one of
        /// those, and a filmstrip's worth of pictures waiting on every one
        /// of them stood still for good.
        private let queue = DispatchQueue(label: "Thread Twine thumbnails", qos: .utility)

        func image(_ url: URL, at seconds: Double, side: Int) async -> CGImage? {
            await withCheckedContinuation { done in
                queue.async { done.resume(returning: self.painter(url)?.image(at: seconds, side: side)) }
            }
        }

        /// Of the project as it is on disk now: a picture is kept there under
        /// the date of the save it shows.
        private func painter(_ url: URL) -> TwinePainter? {
            let path = TwineProject.document(in: url).path
            let saved = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            return open.withLock { open in
                if let found = open.first(where: { $0.url == url && $0.saved == saved }) { return found.painter }
                guard let project = try? TwineProject(url) else { return nil }
                open.removeAll { $0.url == url }
                open.append((url, saved, TwinePainter(project)))
                if open.count > 3 { open.removeFirst() }
                return open.last?.painter
            }
        }

        func forget(_ urls: Set<URL>) { open.withLock { $0.removeAll { urls.contains($0.url) } } }
    }

    /// Upright pictures of a video, no larger than a thumbnail needs.
    nonisolated private static func generator(_ url: URL) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: pictureSide, height: pictureSide)
        return generator
    }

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
            let generator = generator(url)
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
            return try? await generator.image(at: CMTime(value: second, timescale: 1)).image
        case .twine:
            return await painters.image(url, at: Double(second), side: Int(pictureSide))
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
