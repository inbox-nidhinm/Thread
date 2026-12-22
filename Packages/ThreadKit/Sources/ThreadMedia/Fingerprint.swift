import CryptoKit
import Foundation
import ThreadModel
import ThreadTwine

public enum Fingerprint {
    /// How much of each end of a file is read: enough to tell files apart,
    /// little enough to be quick for a file of many gigabytes.
    static let sampleSize = 1 << 20

    /// The file's size and a SHA-256 of its first and last megabyte (all of
    /// it when it is smaller than two). A Twine project is a folder: its
    /// document stands for it.
    public static func of(_ url: URL) throws -> MediaFingerprint {
        let url = TwineProject.isProject(url) ? TwineProject.document(in: url) : url
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        var hasher = SHA256()
        try handle.seek(toOffset: 0)
        if size <= UInt64(sampleSize * 2) {
            if let all = try handle.readToEnd() { hasher.update(data: all) }
        } else {
            if let head = try handle.read(upToCount: sampleSize) { hasher.update(data: head) }
            try handle.seek(toOffset: size - UInt64(sampleSize))
            if let tail = try handle.read(upToCount: sampleSize) { hasher.update(data: tail) }
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return MediaFingerprint(byteCount: Int64(size), sampleHash: hash)
    }
}
