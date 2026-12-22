import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ThreadPlayback

struct StillPictureTests {
    static func picture(space: CFString, alpha: Bool, bits: Int = 8) throws -> CGImage {
        let info = (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let c = try #require(CGContext(data: nil, width: 67, height: 41, bitsPerComponent: bits, bytesPerRow: 0,
                                       space: CGColorSpace(name: space)!, bitmapInfo: info))
        for x in 0..<67 {
            for y in 0..<41 {
                c.setFillColor(red: Double(x) / 66, green: Double(y) / 40, blue: Double((x * 7 + y * 3) % 41) / 40, alpha: alpha ? Double(x % 5) / 4 : 1)
                c.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return try #require(c.makeImage())
    }

    static func drawn(_ image: CIImage) -> [UInt8] {
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAh])
        var bytes = [UInt8](repeating: 0, count: 67 * 41 * 4)
        context.render(image, toBitmap: &bytes, rowBytes: 67 * 4, bounds: CGRect(x: 0, y: 0, width: 67, height: 41), format: .BGRA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes
    }

    /// Drawn from shared memory it looks as it did from the `CGImage`.
    @Test(arguments: [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.adobeRGB1998].map { $0 as String }, [false, true])
    func looksTheSame(space: String, alpha: Bool) throws {
        let picture = try Self.picture(space: space as CFString, alpha: alpha)
        let shared = try #require(StillPicture.shared(picture))
        #expect(shared.extent == CIImage(cgImage: picture).extent)
        let a = Self.drawn(shared), b = Self.drawn(CIImage(cgImage: picture))
        let furthest = zip(a, b).map { abs(Int($0) - Int($1)) }.max()!
        #expect(furthest <= 1)
        #expect(Set(a).count > 50)
    }

    @Test func deepPicturesStayAsTheyAre() throws {
        #expect(StillPicture.shared(try Self.picture(space: CGColorSpace.sRGB, alpha: false, bits: 16)) == nil)
        #expect(StillPicture(try Self.picture(space: CGColorSpace.sRGB, alpha: false, bits: 16)).image.extent.width == 67)
    }

    @Test func readsUprightAndHeldToItsSide() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "still-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let to = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        // Stored on its side: 6 is a quarter turn.
        CGImageDestinationAddImage(to, try Self.picture(space: CGColorSpace.sRGB, alpha: false), [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(to))
        let whole = try #require(StillPicture.read(url, side: 3840)), small = try #require(StillPicture.read(url, side: 20))
        #expect(whole.image.extent.size == CGSize(width: 41, height: 67) && whole.cost == 41 * 67 * 4)
        #expect(small.image.extent.height == 20)
        try Data("garbage".utf8).write(to: url)
        #expect(StillPicture.read(url, side: 20) == nil)
        #expect(StillPicture.read(url.appending(path: "none"), side: 20) == nil)
    }
}
