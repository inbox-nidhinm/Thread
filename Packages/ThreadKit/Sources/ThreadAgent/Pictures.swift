import CoreGraphics
import Foundation
import ImageIO
import ThreadEditing
import ThreadExport
import ThreadModel
import UniformTypeIdentifiers

/// The frames an AI asks to see, drawn as an export draws them, away from
/// the main thread. JPEG, a tenth of a PNG's size for footage; several times
/// are one sheet, which costs an AI no more to look at than one picture.
extension ThreadAgent {
    static let mostFrames = 25

    func render(_ a: Arguments, _ editor: any AgentEditor) async throws -> ToolOutput {
        let project = editor.store.project
        var sequence = project.sequences[0]
        var asked: [Rational]
        if let text = a.string("media_id") {
            let asset = try Finder(project).asset(text)
            guard asset.kind != .audio else { throw AgentError("\(asset.name) is sound, with no picture") }
            // The file alone, in a sequence of its own.
            sequence = EditSequence(name: "", format: Placement.format(of: asset))
            let length = asset.kind == .image ? Rational(1) : asset.info.duration ?? .zero
            sequence.videoTracks[0].clips = [Clip(mediaID: asset.id, start: .zero, duration: max(length, sequence.format.frameRate.frameDuration))]
            asked = try times(a, sequence.format.frameRate)
            if asked.isEmpty { asked = [.zero] }
        } else {
            guard !sequence.isEmpty else { throw AgentError("There is nothing on the timeline yet. media_id shows a file.") }
            asked = try times(a, sequence.format.frameRate)
            if asked.isEmpty { asked = [editor.playhead] }
        }
        guard asked.count <= Self.mostFrames else { throw AgentError("At most \(Self.mostFrames) times in one picture") }
        let last = sequence.duration - sequence.format.frameRate.frameDuration
        let held = asked.map { max(min($0, last), .zero) }
        let stills = held.map { time in
            SequenceStill(sequence, at: time) { id in project.asset(id).flatMap(editor.file(of:)) }
        }
        let size = try a.int("size", 64...2048) ?? 1024
        // The open comments on each frame, which nothing else ever draws.
        let shows = try a.bool("comments") == true && !a.has("media_id"), rate = sequence.format.frameRate
        let marks = held.map { time in shows ? sequence.comments.filter { !$0.isResolved && $0.isAt(time, rate: rate) } : [] }
        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { Sheet.jpeg(stills, comments: marks, longSide: size) }).value else {
            throw AgentError("That could not be drawn: a file in it is missing or cannot be read.")
        }
        return ToolOutput(["times": .array(held.map(Outline.seconds))], jpeg: jpeg)
    }
}

extension Placement {
    static func format(of asset: MediaAsset) -> SequenceFormat {
        var format = format(from: asset, keeping: SequenceFormat())
        if let w = asset.info.pixelWidth, let h = asset.info.pixelHeight, w > 0, h > 0 {
            format.width = w
            format.height = h
        }
        return format
    }
}

enum Sheet {
    private static let gap = 4

    /// The frames in a grid as near square on the sheet as they fit; one
    /// alone fills it.
    static func jpeg(_ stills: [SequenceStill], comments: [[Comment]] = [], longSide: Int) -> Data? {
        guard let first = stills.first else { return nil }
        let columns = Self.columns(stills.count, first.size)
        let rows = (stills.count + columns - 1) / columns
        let whole = (width: Double(first.size.width) * Double(columns), height: Double(first.size.height) * Double(rows))
        let scale = min(Double(longSide) / max(whole.width, whole.height), 1)
        let each = Int((Double(max(first.size.width, first.size.height)) * scale).rounded())
        // A few at once: each opens its file and decodes to its moment.
        let drawn = Drawn(count: stills.count)
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        for (i, still) in stills.enumerated() { 
            let notes = comments.indices.contains(i) ? comments[i] : []
            queue.addOperation {
                let image = still.image(longSide: max(each, 16))
                drawn[i] = notes.isEmpty ? image : image.flatMap { marked($0, notes) }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        let images = drawn.images.compactMap { $0 }
        guard images.count == stills.count else { return nil }
        guard images.count > 1 else { return encode(images[0]) }

        let w = images[0].width, h = images[0].height
        guard let sheet = CGContext(data: nil, width: w * columns + gap * (columns - 1), height: h * rows + gap * (rows - 1), bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        sheet.setFillColor(gray: 1, alpha: 1)
        sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
        for (i, image) in images.enumerated() {
            sheet.draw(image, in: CGRect(x: i % columns * (w + gap), y: sheet.height - h - i / columns * (h + gap), width: w, height: h))
        }
        return sheet.makeImage().flatMap(encode)
    }

    /// A frame with its comments on it: each line as the viewer draws it,
    /// and a white-edged dot where the pin points.
    static func marked(_ image: CGImage, _ comments: [Comment]) -> CGImage? {
        let w = Double(image.width), h = Double(image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // The brush's orange, as `Theme.comment`, and its weight on a viewer
        // about a thousand points wide.
        let orange = CGColor(srgbRed: 0xEE / 255, green: 0x84 / 255, blue: 0x2B / 255, alpha: 1), line = max(max(w, h) / 250, 2)
        func place(_ p: Comment.Point) -> CGPoint { CGPoint(x: p.x * w, y: (1 - p.y) * h) }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(orange)
        context.setLineWidth(line)
        for comment in comments where comment.stroke.count > 1 {
            context.addLines(between: comment.stroke.map(place))
            context.strokePath()
        }
        context.setFillColor(orange)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineWidth(line / 2)
        for comment in comments {
            let tip = place(comment.point), r = line * 1.75
            context.addEllipse(in: CGRect(x: tip.x - r, y: tip.y - r, width: r * 2, height: r * 2))
            context.drawPath(using: .fillStroke)
        }
        return context.makeImage()
    }

    static func columns(_ count: Int, _ size: (width: Int, height: Int)) -> Int {
        (1...count).min { a, b in side(a, count, size) < side(b, count, size) } ?? 1
    }

    private static func side(_ columns: Int, _ count: Int, _ size: (width: Int, height: Int)) -> Int {
        max(columns * size.width, (count + columns - 1) / columns * size.height)
    }

    private static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private final class Drawn: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [CGImage?]
        init(count: Int) { made = Array(repeating: nil, count: count) }
        var images: [CGImage?] { lock.withLock { made } }
        subscript(i: Int) -> CGImage? {
            get { lock.withLock { made[i] } }
            set { lock.withLock { made[i] = newValue } }
        }
    }
}
