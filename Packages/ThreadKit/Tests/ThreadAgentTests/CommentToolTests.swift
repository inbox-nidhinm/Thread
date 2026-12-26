import CoreGraphics
import Foundation
import ImageIO
import Testing
import ThreadEditing
import ThreadModel
@testable import ThreadAgent

/// Comments through the AI tools: read, looked at, acted on, resolved and
/// left.
@MainActor
struct CommentToolTests {
    private typealias Comment = ThreadModel.Comment

    private func leave(_ comment: Comment, on b: Bench) { b.editor.store.perform(.sequence(b.editor.sequence.id, .addComment(comment))) }

    @Test func commentsAreReadWithWhereTheyPoint() async throws {
        let b = Bench()
        _ = try await b.placed()
        #expect(try await b.call("get_project")["comments"] == nil)
        leave(Comment(text: "Logo here", time: Rational(2), created: Date(timeIntervalSince1970: 1), point: .init(0.75, 0.25)), on: b)
        leave(Comment(text: "Cut this", time: Rational(8), created: Date(timeIntervalSince1970: 2), point: .init(0.5, 0.5),
                      stroke: [.init(0.5, 0.5), .init(0.25, 0.75), .init(1, 0)], isResolved: true), on: b)
        let all = try #require(try await b.call("get_project")["comments"]?.array)
        #expect(all.map { $0["text"]?.string } == ["Cut this", "Logo here"])
        // 1920 by 1080, from the middle, as a clip's place is.
        #expect(all[1]["x"]?.number == 480 && all[1]["y"]?.number == -270 && all[1]["time"]?.number == 2)
        #expect(all[1]["drawn"] == nil && all[1]["resolved"] == nil)
        #expect(all[0]["drawn"] == ["left": -480, "top": -540, "right": 960, "bottom": 270] && all[0]["resolved"] == true)
        let part = try await b.call("get_project", ["from": 1, "to": 5])
        #expect(part["comments"]?.array?.count == 1)
    }

    @Test func aCommentIsActedOnAndResolved() async throws {
        let b = Bench(), (video, _) = try await b.placed()
        leave(Comment(text: "Quieter", time: Rational(2), point: .init(0.5, 0.5)), on: b)
        let id = try #require(try await b.call("get_project")["comments"]?.array?.first?["id"])
        try await b.call("update_clips", ["clips": [["id": .string(b.id(video.id)), "volume": 0.5]]])
        let done = try await b.call("set_comments", ["comments": [["id": id, "resolved": true]]])
        #expect(done["comments"]?.array?.first?["resolved"] == true && b.editor.sequence.comments[0].isResolved)
        #expect(b.editor.undo(redo: false) == "Resolve Comment" && !b.editor.sequence.comments[0].isResolved)
        #expect(b.editor.sequence.audioTracks[0].clips[0].volume == 0.5)
    }

    @Test func commentsAreLeftChangedAndDeleted() async throws {
        let b = Bench()
        _ = try await b.placed()
        b.editor.playhead = Rational(3)
        let made = try await b.call("set_comments", ["comments": [["text": " Too long? "], ["text": "Ends abruptly", "time": 999, "x": -960, "y": 540]]])
        let s = b.editor.sequence, frame = s.format.frameRate.frameDuration
        #expect(s.comments.map(\.text) == ["Too long?", "Ends abruptly"])
        #expect(s.comments[0].time == Rational(3).floored(to: s.format.frameRate) && s.comments[0].point == .init(0.5, 0.5))
        #expect(s.comments[1].time == (s.duration - frame).floored(to: s.format.frameRate) && s.comments[1].point == .init(0, 1))
        #expect(made["comments"]?.array?.count == 2 && b.editor.store.undoManager.undoActionName == "Add Comments")
        let id = JSONValue.string(b.id(s.comments[0].id))
        try await b.call("set_comments", ["comments": [["id": id, "text": "Shorter"]]])
        #expect(b.editor.sequence.comments[0].text == "Shorter")
        try await b.call("delete", ["comment_ids": [id]])
        #expect(b.editor.sequence.comments.map(\.text) == ["Ends abruptly"])

        // Refused whole, with the project left as it was.
        let before = b.editor.store.project
        for items in [[["text": "Fine"], ["text": "  "]], [["id": "deadbeef", "resolved": true]], [["id": id]], [["text": "Far", "x": 5000]],
                      [["text": "Early", "time": -1]], [["x": 1]], []] as [JSONValue] {
            #expect(await b.refusal("set_comments", ["comments": items]) != nil, "\(items.text)")
        }
        #expect(b.editor.store.project == before)
    }

    @Test func aCommentCanCoverAStretch() async throws {
        let b = Bench()
        _ = try await b.placed()
        let made = try await b.call("set_comments", ["comments": [["text": "Drags", "time": 2, "end": 4], ["text": "Here", "time": 1, "end": 1]]])
        let s = b.editor.sequence
        #expect(s.comments[0].hasLength && s.comments[0].isAt(Rational(3), rate: s.format.frameRate) && !s.comments[1].hasLength)
        let read = try #require(made["comments"]?.array)
        // 23.976: whole seconds fall just off its frames.
        #expect(abs((read.first { $0["text"] == "Drags" }?["end"]?.number ?? 0) - 4) < 0.05)
        #expect(read.first { $0["text"] == "Here" }?["end"] == nil)
        // Asked for a part it reaches into but does not start in.
        #expect(try await b.call("get_project", ["from": 3, "to": 5])["comments"]?.array?.count == 1)
        #expect(await b.refusal("set_comments", ["comments": [["text": "Back", "time": 3, "end": 2]]]) != nil)
    }

    @Test func framesShowWhatWasDrawnOnlyWhenAsked() async throws {
        let b = Bench(), file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let to = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(to))
        b.editor.files[b.picture.id] = file
        try await b.call("add_clips", ["clips": [["media_id": .string(b.id(b.picture.id))]]])
        // Near the top, so a picture drawn upside down fails.
        leave(Comment(text: "This", time: Rational(1), point: .init(0.2, 0.1), stroke: [.init(0.2, 0.1), .init(0.8, 0.1)]), on: b)

        func red(_ arguments: JSONValue, _ x: Double, _ y: Double) async throws -> Int {
            let out = await b.agent.call("render_frame", arguments), data = try #require(out.jpeg)
            let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
            let one = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let w = Double(image.width), h = Double(image.height)
            one.draw(image, in: CGRect(x: -(x * w).rounded(), y: -((1 - y) * h).rounded(), width: w, height: h))
            return Int(one.data!.load(as: UInt8.self))
        }
        #expect(try await red(["times": [1], "comments": true], 0.5, 0.1) > 180)
        #expect(try await red(["times": [1], "comments": true], 0.5, 0.9) < 60)
        #expect(try await red(["times": [1]], 0.5, 0.1) < 60)
        #expect(try await red(["times": [2], "comments": true], 0.5, 0.1) < 60)
    }
}
