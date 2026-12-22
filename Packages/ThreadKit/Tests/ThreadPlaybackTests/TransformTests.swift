import CoreImage
import Foundation
import Testing
import ThreadModel
@testable import ThreadPlayback

/// A clip's transform as drawn: a picture of four colours (red top left,
/// green top right, blue bottom left, white bottom right) in a 400 by 200
/// sequence.
@Suite struct TransformTests {
    static let red = CIColor(red: 1, green: 0, blue: 0), green = CIColor(red: 0, green: 1, blue: 0)
    static let blue = CIColor(red: 0, green: 0, blue: 1)

    static let picture: CIImage = {
        func block(_ c: CIColor, _ x: CGFloat, _ y: CGFloat) -> CIImage {
            CIImage(color: c).cropped(to: CGRect(x: x, y: y, width: 100, height: 50))
        }
        return block(red, 0, 50).composited(over: block(green, 100, 50)).composited(over: block(blue, 0, 0))
            .composited(over: block(.white, 100, 0))
    }()

    /// The colour at a point of the 400 by 200 frame, from its top left,
    /// as letters: r, g, b, w, or k for black. `size` draws it larger or
    /// smaller.
    func colours(_ points: [(CGFloat, CGFloat)], size: CGFloat = 1, below: Bool = false, _ change: (inout ClipTransform) -> Void) -> String {
        var clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(1))
        change(&clip.transform)
        let under = Clip(mediaID: UUID(), start: .zero, duration: Rational(1))
        let sequence = EditSequence(name: "S", format: SequenceFormat(width: 400, height: 200),
                                    videoTracks: (below ? [Track(name: "V1", clips: [under])] : []) + [Track(name: "V2", clips: [clip])])
        let frame = CGRect(x: 0, y: 0, width: 400 * size, height: 200 * size)
        let drawn = Compositor.picture(of: sequence, at: .zero, frame: frame) { c, _ in
            c.id == clip.id ? Self.picture : CIImage(color: Self.green).cropped(to: Self.picture.extent)
        }.picture
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        return points.map { x, y in
            var p = [UInt8](repeating: 0, count: 4)
            context.render(drawn, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: (x * size).rounded(.down), y: ((200 - y) * size).rounded(.down), width: 1, height: 1),
                           format: .RGBA8, colorSpace: nil)
            switch (p[0] > 128, p[1] > 128, p[2] > 128) {
            case (true, false, false): return "r"
            case (false, true, false): return "g"
            case (false, false, true): return "b"
            case (true, true, true): return "w"
            case (false, false, false): return "k"
            default: return "?"
            }
        }.joined()
    }

    static let quarters: [(CGFloat, CGFloat)] = [(100, 50), (300, 50), (100, 150), (300, 150)]

    @Test func untouchedFillsTheFrame() {
        #expect(colours(Self.quarters) { _ in } == "rgbw")
    }

    @Test func movesRightAndDownInSequencePixels() {
        let points: [(CGFloat, CGFloat)] = [(90, 60), (110, 60), (110, 40), (310, 60), (110, 160)]
        for size in [0.5, 1, 2] as [CGFloat] {
            #expect(colours(points, size: size) { $0.x = 100; $0.y = 50 } == "krkgb")
        }
    }

    @Test func scalesAboutItsMiddle() {
        #expect(colours([(90, 90), (110, 90), (290, 110), (310, 110)]) { $0.scale = 0.5 } == "krwk")
    }

    @Test func turnsClockwise() {
        // A quarter turn at half size: 100 wide, 200 high. Red goes from
        // the top left to the top right.
        #expect(colours([(175, 50), (225, 50), (175, 150), (225, 150), (140, 50)]) { $0.scale = 0.5; $0.rotation = 90 } == "brwgk")
    }

    @Test func flips() {
        #expect(colours(Self.quarters) { $0.setFlippedHorizontally(true) } == "grwb")
        #expect(colours(Self.quarters) { $0.setFlippedVertically(true) } == "bwrg")
    }

    @Test func cropsTheSidesAsSeen() {
        #expect(colours([(90, 50), (110, 50), (300, 170), (300, 150)]) { $0.cropLeft = 0.25; $0.cropBottom = 0.2 } == "krkw")
        // Mirroring takes the crop along: the red and blue side stays gone.
        #expect(colours(Self.quarters) { $0.cropLeft = 0.5; $0.setFlippedHorizontally(true) } == "gkwk")
        #expect(colours(Self.quarters) { $0.cropLeft = 0.5; $0.cropRight = 0.5 } == "kkkk")
    }

    @Test func seeThroughShowsTheTrackBelow() {
        #expect(colours([(100, 50)], below: true) { _ in } == "r")
        #expect(colours([(100, 50)], below: true) { $0.opacity = 0.2 } == "g")
        #expect(colours([(100, 50), (30, 50)], below: true) { $0.opacity = 0; $0.scale = 0.5 } == "gg")
        #expect(colours([(110, 60), (30, 50)], below: true) { $0.scale = 0.5 } == "rg")
    }
}
