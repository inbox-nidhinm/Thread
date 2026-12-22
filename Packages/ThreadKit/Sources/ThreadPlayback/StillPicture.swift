import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO

/// A picture file read for the viewer, ready to be drawn at once.
public struct StillPicture: Sendable {
    public let image: CIImage
    /// How much memory it takes, in bytes.
    public let cost: Int

    /// Reads `url` upright, at most `side` pixels on its long side; nil when
    /// it cannot be read. Slow: never on the main thread.
    public static func read(_ url: URL, side: Int) -> StillPicture? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return StillPicture(picture)
    }

    /// A `CGImage` is copied to the graphics chip as it is first drawn, some
    /// 20 ms on the main thread for a large one; this puts it in memory the
    /// chip reads itself. Deeper than 8 bits, or not RGB, it stays as it is,
    /// as that copy would lose some of it.
    init(_ picture: CGImage) {
        image = Self.shared(picture) ?? CIImage(cgImage: picture)
        cost = picture.width * picture.height * max(picture.bitsPerPixel / 8, 4)
    }

    static func shared(_ picture: CGImage) -> CIImage? {
        guard picture.bitsPerComponent == 8, let space = picture.colorSpace, space.model == .rgb else { return nil }
        var made: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true]
        CVPixelBufferCreate(nil, picture.width, picture.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made)
        guard let buffer = made, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: picture.width, height: picture.height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: space])
    }
}
