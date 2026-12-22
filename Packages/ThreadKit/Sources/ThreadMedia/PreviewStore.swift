import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import ThreadTwine
import UniformTypeIdentifiers

/// The pictures and waveforms drawn from media files, kept on disk so a
/// project opens with them ready. Each is named by its file's name, size and
/// date, so it still fits after the file moves and never after it changes.
/// All of it can be made again: a file that cannot be written or read is
/// passed over.
public enum PreviewStore {
    /// The name what is drawn from this file is kept under; nil when the
    /// file is not there.
    public static func key(for file: URL) -> String? {
        let name = file.lastPathComponent
        // A Twine project is a folder; its document says when it changed.
        var file = TwineProject.isProject(file) ? TwineProject.document(in: file) : file
        file.removeAllCachedResourceValues()
        guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        let text = "\(name)|\(size)|\(date.timeIntervalSince1970)"
        return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Pictures

    public static func pictureName(_ key: String, second: Int64) -> String { "\(key)-\(second).img" }

    public static func picture(_ name: String, in folder: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(folder.appending(path: name) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// A JPEG, or a PNG when parts of it are see-through.
    public static func keep(_ image: CGImage, as name: String, in folder: URL) {
        let solid = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, (solid ? UTType.jpeg : .png).identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        if CGImageDestinationFinalize(writer) { write(data as Data, name, folder) }
    }

    // MARK: Waveforms

    public static func waveName(_ key: String) -> String { "\(key).wave" }

    /// Peaks from 0 to 1, a byte each: finer than a track is tall.
    public static func wave(_ name: String, in folder: URL) -> [Float]? {
        (try? Data(contentsOf: folder.appending(path: name)))?.map { Float($0) / 255 }
    }

    public static func keep(_ peaks: [Float], as name: String, in folder: URL) {
        write(Data(peaks.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }), name, folder)
    }

    private static func write(_ data: Data, _ name: String, _ folder: URL) {
        guard (try? ProjectFolders.make(folder)) != nil else { return }
        try? data.write(to: folder.appending(path: name), options: .atomic)
    }

    /// Copies what a project uses to the folder it now keeps it in.
    public static func carry(_ names: Set<String>, from old: URL, to new: URL) {
        guard (try? ProjectFolders.make(new)) != nil else { return }
        for name in names {
            try? FileManager.default.copyItem(at: old.appending(path: name), to: new.appending(path: name))
        }
    }
}
