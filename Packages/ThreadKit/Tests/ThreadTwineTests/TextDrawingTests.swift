import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import ThreadExport
@testable import ThreadModel
@testable import ThreadPlayback
@testable import ThreadTwine

/// A text as drawn and as typed into.
@Suite struct TextDrawingTests {
    /// The box of what is not black in a 400 by 200 sequence's frame, drawn
    /// `size` times as large, and the brightest it gets.
    func ink(_ clip: Clip, size: CGFloat = 1) -> (box: CGRect, brightest: UInt8) {
        let sequence = EditSequence(name: "S", format: SequenceFormat(width: 400, height: 200), videoTracks: [Track(name: "V1", clips: [clip])])
        let w = Int(400 * size), h = Int(200 * size)
        let picture = Compositor.picture(of: sequence, at: .zero, frame: CGRect(x: 0, y: 0, width: w, height: h), twine: { _ in [] }) { c, _ in
            TextPainter.picture(of: c.text!, density: size * c.transform.scale)
        }.picture
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        CIContext().render(picture, toBitmap: &bytes, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        var left = w, right = -1, top = h, bottom = -1, most: UInt8 = 0
        for y in 0..<h {
            for x in 0..<w where bytes[(y * w + x) * 4] > 40 {
                (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
                most = max(most, bytes[(y * w + x) * 4])
            }
        }
        return (CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1), most)
    }

    static func clip(_ words: String, _ change: (inout Clip) -> Void = { _ in }) -> Clip {
        var clip = Clip(text: ClipText(words: words, fontSize: 40), start: .zero, duration: Rational(1))
        change(&clip)
        return clip
    }

    @Test func itIsDrawnAtItsOwnSizeInTheMiddle() {
        let (box, brightest) = ink(Self.clip("HHH"))
        #expect(abs(box.midX - 200) <= 2)
        #expect(abs(box.midY - 100) <= 8)
        // A capital is about 0.7 of the type size, and nothing fits it to the frame.
        #expect((26...31).contains(box.height))
        #expect(brightest == 255)
    }

    @Test func itIsPlacedSizedAndSharpAtAnySize() {
        let plain = ink(Self.clip("H")).box
        let moved = ink(Self.clip("H") { $0.transform = ClipTransform(x: -100, y: 30) }).box
        #expect(moved.midX - plain.midX == -100 && moved.midY - plain.midY == 30)
        let larger = ink(Self.clip("H") { $0.transform.scale = 3 }).box
        #expect(abs(larger.height - plain.height * 3) <= 2)
        let twice = ink(Self.clip("H"), size: 2).box
        #expect(abs(twice.height - plain.height * 2) <= 2)
    }

    @Test func itsColourCanBeSeeThrough() {
        let half = ink(Self.clip("HHH") { $0.text?.colour = "#FFFFFF80" }).brightest
        #expect((126...130).contains(half))
    }

    @Test func anEmptyTextHasALineForItsCaretAndDrawsNothing() {
        let empty = TextTyping(ClipText(words: "", fontSize: 40)), line = TextTyping(ClipText(words: "H", fontSize: 40))
        #expect(empty.size.height == line.size.height && empty.size.height > 40)
        #expect(empty.caret.height == line.caret.height)
        #expect(ink(Self.clip("")).box.width < 0 || ink(Self.clip("")).brightest == 0)
    }

    @Test func typingChangesTheWordsAndMovesTheCaret() {
        var t = TextTyping(ClipText(words: "Hello", fontSize: 40))
        t.insert(" world")
        t.insert("\n")
        t.insert("two")
        #expect(t.text.words == "Hello world\ntwo")
        t.move(.up)
        t.move(.lineEnd)
        t.delete(.wordBackward)
        #expect(t.text.words == "Hello \ntwo")
        t.place(at: CGPoint(x: 0, y: 0))
        t.move(.right, extending: true)
        #expect(t.selectedText == "H")
        t.selectAll()
        t.insert("é👍🏽")
        t.delete(.backward)
        #expect(t.text.words == "é")
    }

    @Test func changingTheTypeKeepsTheCaretAndNewWordsMoveIt() {
        var t = TextTyping(ClipText(words: "Hello", fontSize: 40))
        t.move(.left)
        t.text.fontSize = 80
        #expect(t.selection.location == 4)
        t.text.words = "Hi"
        #expect(t.selection.location == 2)
    }

    @Test func anExportNeedsNoFileForIt() {
        let sequence = EditSequence(name: "S", format: SequenceFormat(width: 400, height: 200),
                                    videoTracks: [Track(name: "V1", clips: [Self.clip("HHH")])])
        #expect(SequenceStill(sequence, at: .zero) { _ in nil }.png(longSide: 200) != nil)
    }

    @Test func aMovieOfNothingButTextShowsIt() async throws {
        let sequence = EditSequence(name: "S", format: SequenceFormat(width: 400, height: 200),
                                    videoTracks: [Track(name: "V1", clips: [Self.clip("HHH")])])
        let url = FileManager.default.temporaryDirectory.appending(path: "text-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try SequenceExporter.export(sequence, media: [:], settings: ExportSettings(kind: .proRes, range: .zero..<Rational(1), sound: false),
                                    to: url, job: ExportJob()) { _ in }
        let image = try await AVAssetImageGenerator(asset: AVURLAsset(url: url)).image(at: .zero).image
        #expect(image.width == 400)
        var bytes = [UInt8](repeating: 0, count: 400 * 200 * 4)
        CIContext().render(CIImage(cgImage: image), toBitmap: &bytes, rowBytes: 1600, bounds: CGRect(x: 0, y: 0, width: 400, height: 200),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let lit = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 200 }.count
        #expect((500...4000).contains(lit))
    }
}
