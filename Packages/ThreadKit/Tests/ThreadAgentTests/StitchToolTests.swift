import Foundation
import Testing
import ThreadEditing
import ThreadModel
@testable import ThreadAgent

@MainActor
struct StitchToolTests {
    @Test func givesBackTheClipAboveAndItsProject() async throws {
        let b = Bench(), (video, _) = try await b.placed()
        let made = try await b.call("stitch", ["clip_id": .string(b.id(video.id))])
        #expect(made["twine_project"]?.string == "/Graphics.twine")
        #expect(made["clips"]?.array?.count == 1 && made["clips"]?.array?[0]["track"]?.string == "V2")
        let above = try #require(b.editor.sequence.videoTracks[1].clips.first)
        #expect(above.start == video.start && above.duration == video.duration)
        #expect(b.editor.sequence.clip(video.id) == video)
        // The clip made is a Twine project itself.
        #expect(await b.refusal("stitch", ["clip_id": .string(b.id(above.id))])?.contains("Twine project already") == true)
        try await b.call("undo")
        #expect(b.editor.sequence.videoTracks.count < 2 || b.editor.sequence.videoTracks[1].clips.isEmpty)
    }

    @Test func aLockedTrackIsNoHindrance() async throws {
        let b = Bench(), (video, _) = try await b.placed()
        try await b.call("set_tracks", ["tracks": [["track": "V1", "locked": true]]])
        try await b.call("stitch", ["clip_id": .string(b.id(video.id))])
    }

    @Test func refusesWhatCannotBeStitched() async throws {
        let b = Bench(), (video, audio) = try await b.placed(), id = JSONValue.string(b.id(video.id))
        #expect(await b.refusal("stitch") == "clip_id is needed")
        #expect(await b.refusal("stitch", ["clip_id": .string(b.id(audio.id))])?.contains("not a sound") == true)
        b.editor.missing = [b.video.id]
        #expect(await b.refusal("stitch", ["clip_id": id])?.contains("cannot be found") == true)
        b.editor.missing = []
        b.editor.busy = AgentError("dragging")
        #expect(await b.refusal("stitch", ["clip_id": id]) == "dragging")
        b.editor.busy = nil
        b.editor.stitched = .failure(AgentError("no room"))
        #expect(await b.refusal("stitch", ["clip_id": id]) == "no room")
    }

    @Test func aLongOneGoesOnAfterTheReply() async throws {
        let b = Bench(), (video, _) = try await b.placed()
        b.editor.stitched = nil
        #expect(try await b.call("stitch", ["clip_id": .string(b.id(video.id))])["stitching"] == true)
        #expect(try await b.call("get_status")["projects"]?.array?[0]["working"]?.string == "Stitching")
    }
}

/// A text on the timeline as the tools show it.
@MainActor @Suite struct TextOutlineTests {
    @Test func aTextShowsItsWordsAndNoMedia() async throws {
        let bench = Bench()
        let clip = Clip(text: ClipText(words: "Hello", fontSize: 72), start: .zero, duration: Rational(5))
        bench.editor.store.perform(.sequence(bench.editor.sequence.id, .place([PlacedClip(clip: clip, kind: .video, track: 1)])))
        let shown = try await bench.call("get_project").text
        #expect(shown.contains("\"words\":\"Hello\""))
        #expect(await bench.refusal("stitch_in_twine", ["clip_id": .string(bench.id(clip.id))]) != nil)
    }
}
