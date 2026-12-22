import Foundation
import ThreadModel
import ThreadTwine

/// Makes the Twine project of Add Graphics in Twine for one clip. It reads
/// and copies files, so it belongs off the main thread.
public enum GraphicsProject {
    /// `file` is the clip's own; `mark` is what tells it from others.
    /// `isHeard`: whether the clip has its sound in the sequence.
    public static func make(for clip: Clip, of asset: MediaAsset, file: URL, isHeard: Bool, in format: SequenceFormat,
                            to package: URL, job: ExportJob = ExportJob()) throws {
        guard let width = asset.info.pixelWidth, let height = asset.info.pixelHeight, width > 0, height > 0 else {
            throw GraphicsError.unreadable(asset.name)
        }
        let isPicture = asset.kind == .image
        let changed = !isPicture && (clip.speed != Rational(1) || clip.isReversed)
        let folder = package.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        guard changed || isPicture && !TwineGraphics.holdsPicture(width: width, height: height) else {
            let footage = TwineGraphics.Footage(id: asset.id, url: file, name: asset.name, width: width, height: height,
                                                length: isPicture ? nil : asset.info.duration?.seconds ?? clip.sourceEnd.seconds,
                                                start: isPicture ? 0 : clip.sourceStart.seconds, isHeard: !isPicture && isHeard,
                                                mark: asset.fingerprint.sampleHash)
            return try TwineGraphics(format: format, length: clip.duration, footage: footage, transform: clip.transform).write(to: package)
        }

        // Twine plays a video forwards at its own speed, so one slowed, sped
        // up, reversed or frozen is written as it plays here, and that is
        // the guide.
        let small = min(Double(largestSide) / Double(max(width, height)), 1)
        func even(_ side: Int) -> Int { max(Int((Double(side) * small / 2).rounded()) * 2, 2) }
        var plain = Clip(mediaID: asset.id, start: .zero, sourceStart: clip.sourceStart, duration: clip.duration)
        plain.speed = clip.speed
        plain.isReversed = clip.isReversed
        let size = SequenceFormat(width: even(width), height: even(height), frameRate: format.frameRate,
                                  dynamicRange: asset.info.colour?.dynamicRange ?? .sdr)
        let alone = EditSequence(name: asset.name, format: size, videoTracks: [Track(name: "V1", clips: [plain])], audioTracks: [])
        let files = FileManager.default
        let aside = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        defer { try? files.removeItem(at: aside) }
        let movie = aside.appending(path: (asset.name as NSString).deletingPathExtension + ".mp4")
        try SequenceExporter.export(alone, media: [asset.id: ExportMedia(url: file, kind: asset.kind, name: asset.name)],
                                    settings: ExportSettings(kind: .hevc, range: .zero..<clip.duration, sound: false),
                                    to: movie, job: job) { _ in }
        let footage = TwineGraphics.Footage(id: asset.id, url: movie, name: asset.name, width: size.width, height: size.height,
                                            length: clip.duration.seconds, start: 0, isHeard: false, mark: UUID().uuidString)
        try TwineGraphics(format: format, length: clip.duration, footage: footage, transform: clip.transform).write(to: package)
    }

    /// The longest side a movie is written at.
    private static let largestSide = 4096
}

public enum GraphicsError: LocalizedError {
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): "\(name) could not be read."
        }
    }
}
