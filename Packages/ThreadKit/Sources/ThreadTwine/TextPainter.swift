import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation
import Synchronization
import ThreadModel
internal import MotionEvaluation
internal import MotionModel

/// A text clip's picture, set by Twine's own code so the same words look the
/// same in both apps. The viewer, exports and small pictures all draw it
/// here, at the size it is seen, so it is sharp however large it is made.
public enum TextPainter {
    /// The words' box, in the sequence's pixels.
    public static func size(of text: ClipText) -> CGSize {
        let size = TextLayout.size(of: text.words, style: text.style, width: nil)
        return CGSize(width: size.width, height: size.height)
    }

    /// The words with nothing behind them, in the sequence's pixels about
    /// the middle of their box, drawn with `density` pixels to each of those.
    public static func picture(of text: ClipText, density: Double) -> CIImage {
        guard density.isFinite, density > 0, !text.words.isEmpty else { return .empty() }
        let key = Key(text: text, density: density)
        if let known = drawn.withLock({ $0.find(key) }) { return known }
        guard let made = draw(text, density) else { return .empty() }
        drawn.withLock { $0.keep(made.image, cost: made.cost, for: key) }
        return made.image
    }

    /// The longest side drawn. Text made larger still is a little soft.
    private static let longest = 8192.0

    private static func draw(_ text: ClipText, _ wanted: Double) -> (image: CIImage, cost: Int)? {
        let (lines, box) = TextLayout.layout(text.words, style: text.style, width: nil)
        // Room for letters that reach out of their box, the same on both
        // sides so the middle stays the middle.
        let margin = text.fontSize * 0.5
        let density = min(wanted, longest / (max(box.width, box.height) + margin * 2))
        // Even, so the middle falls between two pixels, as a frame's does,
        // and the letters are not smeared over their neighbours.
        func side(_ length: Double) -> Int { max(Int(((length / 2 + margin) * density).rounded(.up)) * 2, 2) }
        let width = side(box.width), height = side(box.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var made: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true]
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made)
        guard let buffer = made, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.scaleBy(x: density, y: density)
        context.setShouldSmoothFonts(false)
        let (r, g, b, a) = text.rgba
        for line in lines {
            // Core Graphics counts up from the foot, the layout down from the top.
            context.textPosition = CGPoint(x: line.origin.x - box.width / 2, y: box.height / 2 - line.origin.y)
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: a))
            CTLineDraw(line.line, context)
        }
        let image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: space])
            .transformed(by: CGAffineTransform(translationX: -CGFloat(width) / 2, y: -CGFloat(height) / 2)
                .concatenating(CGAffineTransform(scaleX: 1 / density, y: 1 / density)))
        return (image, width * height * 4)
    }

    // MARK: Kept

    private struct Key: Hashable {
        let text: ClipText, density: Double
    }

    /// The last pictures drawn: a text is the same on every frame it shows.
    private struct Kept {
        private var pictures: [Key: (image: CIImage, cost: Int, used: Int)] = [:]
        private var clock = 0
        private var cost = 0
        private static let most = 256 << 20

        mutating func find(_ key: Key) -> CIImage? {
            clock += 1
            pictures[key]?.used = clock
            return pictures[key]?.image
        }

        mutating func keep(_ image: CIImage, cost new: Int, for key: Key) {
            clock += 1
            if let old = pictures[key] { cost -= old.cost }
            pictures[key] = (image, new, clock)
            cost += new
            while cost > Self.most, pictures.count > 1, let oldest = pictures.min(by: { $0.value.used < $1.value.used }) {
                cost -= oldest.value.cost
                pictures[oldest.key] = nil
            }
        }
    }

    private static let drawn = Mutex(Kept())
}

/// The Mac's fonts, as the inspector lists them.
public enum TextFonts {
    public static var system: String { TextLayout.systemFamily }
    public static var families: [String] { TextLayout.installedFamilies }
    public static func isInstalled(_ family: String) -> Bool { TextLayout.isInstalled(family) }
    /// Reads the list in the background, which takes a moment the first time.
    public static func readAhead() { TextLayout.readFontsAhead() }
}

extension ClipText {
    var style: TextStyle {
        let across: TextAlignment = switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        return TextStyle(fontFamily: fontFamily, fontWeight: fontWeight, fontSize: min(max(fontSize, Self.fontSizes.lowerBound), Self.fontSizes.upperBound),
                         alignment: across, letterSpacing: 0, lineHeight: nil)
    }
}
