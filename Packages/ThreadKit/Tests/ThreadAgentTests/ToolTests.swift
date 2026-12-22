import CoreGraphics
import Foundation
import ImageIO
import Testing
import ThreadEditing
import ThreadModel
@testable import ThreadAgent

@MainActor
struct ToolTests {
    @Test func addingAppendsLinkedClipsAndSetsTheFormat() async throws {
        let b = Bench(), v = JSONValue.string(b.id(b.video.id))
        let made = try await b.call("add_clips", ["clips": [["media_id": v, "in": 2, "out": 5], ["media_id": v, "in": 10, "out": 12, "only": "video"]]])
        let s = b.editor.sequence
        #expect(s.format.width == 1920 && s.format.frameRate == .film)
        #expect(s.videoTracks[0].clips.count == 2 && s.audioTracks[0].clips.count == 1)
        #expect(s.videoTracks[0].clips[0].linkID == s.audioTracks[0].clips[0].linkID)
        #expect(s.videoTracks[0].clips[1].start == s.videoTracks[0].clips[0].end)
        #expect(s.videoTracks[0].clips[1].linkID == nil)
        #expect(made["clips"]?.array?.count == 3)
        // Both are one undo step.
        try await b.call("undo")
        #expect(b.editor.sequence.isEmpty)
        #expect(b.editor.sequence.format.width == 3840)
    }

    @Test func timesReadBackAsTheSameFrame() async throws {
        let rate = FrameRate.film
        for frame in stride(from: Int64(0), through: 200_000, by: 97) {
            let time = Rational(frame) * rate.frameDuration
            #expect(Arguments.frame(Outline.seconds(time).number!, rate) == time)
        }
    }

    @Test func insertPushesAndOverwriteReplaces() async throws {
        let b = Bench()
        _ = try await b.placed()
        let p = JSONValue.string(b.id(b.picture.id))
        try await b.call("add_clips", ["mode": "insert", "clips": [["media_id": p, "at": 10, "duration": 2]]])
        #expect(abs(b.editor.sequence.duration.seconds - 22) < 0.1)
        try await b.call("add_clips", ["mode": "overwrite", "clips": [["media_id": p, "at": 0, "duration": 3, "track": "V3"]]])
        #expect(b.editor.sequence.videoTracks.count == 3)
        #expect(abs(b.editor.sequence.duration.seconds - 22) < 0.1)
        #expect(await b.refusal("add_clips", ["mode": "insert", "clips": [["media_id": p]]]) == "at is needed, in seconds, on the first clip")
    }

    @Test func updatesAreOneStepAndAllOrNothing() async throws {
        let b = Bench(), (video, audio) = try await b.placed(), id = JSONValue.string(b.id(video.id))
        try await b.call("update_clips", ["clips": [["id": id, "trim_start": 2, "start": 0, "volume": 0.5, "scale": 1.5, "flip_h": true, "crop_left": 0.1]]])
        let s = b.editor.sequence, clip = s.clip(video.id)!
        #expect(clip.start == .zero && abs(clip.sourceStart.seconds - 2) < 0.05)
        #expect(clip.transform.scale == 1.5 && clip.transform.cropLeft == 0.1 && clip.transform.isFlippedHorizontally)
        #expect(s.clip(audio.id)!.volume == 0.5 && s.clip(audio.id)!.start == .zero)
        let before = b.editor.store.project
        #expect(await b.refusal("update_clips", ["clips": [["id": id, "opacity": 0.2], ["id": "deadbeef", "opacity": 1]]]) != nil)
        #expect(b.editor.store.project == before)
        try await b.call("undo")
        #expect(b.editor.sequence.clip(video.id) == video)
    }

    @Test func removingRangesKeepsPictureAndSoundTogether() async throws {
        let b = Bench(), (video, _) = try await b.placed()
        try await b.call("add_clips", ["mode": "overwrite", "clips": [["media_id": .string(b.id(b.sound.id)), "at": 1, "audio_track": "A2", "out": 15]]])
        let whole = b.editor.sequence.duration.seconds
        let out = try await b.call("remove_ranges", ["ranges": [["from": 8, "to": 9], ["from": 2, "to": 4], ["from": 3, "to": 5]]])
        #expect(abs(out["removed"]!.number! - 4) < 0.05)
        let s = b.editor.sequence
        #expect(abs(s.duration.seconds - (whole - 4)) < 0.05)
        #expect(s.videoTracks[0].clips.map(\.start) == s.audioTracks[0].clips.map(\.start))
        #expect(s.videoTracks[0].clips.map(\.sourceStart) == s.audioTracks[0].clips.map(\.sourceStart))
        #expect(s.videoTracks[0].clips.count == 3 && s.clip(video.id) != nil)
        // No gaps, on any track.
        for track in [s.videoTracks[0], s.audioTracks[0], s.audioTracks[1]] {
            for (a, b) in zip(track.clips, track.clips.dropFirst()) { #expect(a.end == b.start) }
        }
        try await b.call("undo")
        #expect(abs(b.editor.sequence.duration.seconds - whole) < 0.001)
    }

    @Test func removingARangeLeavesALinkedClipOutsideIt() async throws {
        // A J cut: sound from 3, picture from 5. Taking out 4 to 6 must not
        // take the second of sound before it.
        let b = Bench(), (video, audio) = try await b.placed()
        try await b.call("update_clips", ["clips": [["id": .string(b.id(audio.id)), "trim_start": 3, "alone": true], ["id": .string(b.id(video.id)), "trim_start": 5, "alone": true]]])
        try await b.call("remove_ranges", ["ranges": [["from": 4, "to": 6]]])
        #expect(b.editor.sequence.clip(audio.id)?.end == Arguments.frame(4, .film))
        #expect(b.editor.sequence.clip(video.id) == nil)
    }

    @Test func splitDeleteAndArrange() async throws {
        let b = Bench(), (video, _) = try await b.placed(), id = JSONValue.string(b.id(video.id))
        try await b.call("split", ["times": [5, "00:00:10:00"], "clip_ids": [id]])
        #expect(b.editor.sequence.videoTracks[0].clips.count == 3 && b.editor.sequence.audioTracks[0].clips.count == 3)
        let middle = b.editor.sequence.videoTracks[0].clips[1]
        try await b.call("delete", ["clip_ids": [.string(b.id(middle.id))], "close_gaps": true])
        #expect(b.editor.sequence.videoTracks[0].clips.count == 2)
        try await b.call("arrange", ["do": "duplicate", "clip_ids": [id]])
        #expect(b.editor.sequence.videoTracks.flatMap(\.clips).count == 3)
        try await b.call("arrange", ["do": "freeze", "clip_ids": [id], "time": 1])
        #expect(b.editor.sequence.videoTracks.flatMap(\.clips).filter(\.isFreeze).count == 1)
        try await b.call("arrange", ["do": "detach", "clip_ids": [id]])
        #expect(b.editor.sequence.clip(video.id)?.linkID == nil)
        #expect(await b.refusal("delete", ["media_ids": [.string(b.id(b.video.id))]])?.contains("with_clips") == true)
        try await b.call("delete", ["media_ids": [.string(b.id(b.video.id))], "with_clips": true])
        #expect(b.editor.sequence.isEmpty)
    }

    @Test func transitionsMarkersTracksAndSettings() async throws {
        let b = Bench(), (video, _) = try await b.placed(), id = JSONValue.string(b.id(video.id))
        let made = try await b.call("set_transitions", ["transitions": [["clip_id": id, "edge": "start", "kind": "dipToColour", "colour": "#ff0000", "duration": 0.5]]])
        #expect(made["clips"]?.array?.first?["transition_in"]?["colour"]?.string == "#FF0000")
        try await b.call("delete", ["transition_ids": [made["clips"]!.array![0]["transition_in"]!["id"]!]])
        #expect(b.editor.sequence.clip(video.id)?.transitionIn == nil)
        let marker = try await b.call("set_markers", ["markers": [["time": 3, "name": "Here"]]])["markers"]!.array![0]["id"]!
        try await b.call("set_markers", ["markers": [["id": marker, "name": "There"]]])
        #expect(b.editor.sequence.markers.map(\.name) == ["There"])
        try await b.call("set_tracks", ["tracks": [["track": "A1", "muted": true], ["track": "V1", "locked": true]]])
        #expect(b.editor.sequence.audioTracks[0].isMuted)
        #expect(await b.refusal("update_clips", ["clips": [["id": id, "start": 2]]])?.contains("locked") == true)
        #expect(await b.refusal("add_clips", ["clips": [["media_id": .string(b.id(b.video.id))]]])?.contains("locked") == true)
        try await b.call("set_sequence", ["width": 1080, "height": 1920, "fps": 29.97, "soft_fade": 0.02])
        #expect(b.editor.sequence.format.frameRate == .ntsc30 && b.editor.sequence.keepsFormat)
        #expect(await b.refusal("set_sequence", ["fps": 12]) != nil)
    }

    /// Whatever an AI sends, the app stays up and the project is not harmed.
    @Test func wildArgumentsAreRefused() async throws {
        let b = Bench(), (video, _) = try await b.placed(), id = JSONValue.string(b.id(video.id))
        let before = b.editor.store.project
        for (tool, arguments) in [
            ("update_clips", ["clips": [["id": id, "start": 1e300]]]), ("update_clips", ["clips": [["id": id, "speed": 0]]]),
            ("update_clips", ["clips": [["id": id, "track": "A1"]]]), ("update_clips", ["clips": [["id": id, "volume": -1]]]),
            ("update_clips", ["clips": "all"]), ("split", ["times": ["x:y"]]), ("split", ["times": [-4]]), ("add_clips", [:]),
            ("add_clips", ["clips": [["media_id": "nope"]]]), ("add_clips", ["clips": [["media_id": .string(b.id(b.video.id)), "in": 30]]]),
            ("add_clips", ["mode": "overwrite", "clips": [["media_id": .string(b.id(b.video.id)), "at": 0, "track": "V1000000"]]]),
            ("remove_ranges", ["ranges": [["from": 5, "to": 1]]]), ("arrange", ["do": "dance"]), ("delete", [:]), ("nothing", [:]),
            ("set_markers", ["markers": [["time": -1]]]), ("export", ["from": 9, "to": 3]), ("render_frame", ["times": .array(Array(repeating: 1, count: 40))]),
        ] as [(String, JSONValue)] {
            #expect(await b.refusal(tool, arguments) != nil, "\(tool) \(arguments.text)")
        }
        #expect(b.editor.store.project == before)
    }

    @Test func nothingChangesWhileThePersonIsBusy() async throws {
        let b = Bench()
        b.editor.busy = AgentError("in the middle of a drag")
        #expect(await b.refusal("add_clips", ["clips": [["media_id": .string(b.id(b.video.id))]]]) == "in the middle of a drag")
        #expect(b.editor.sequence.isEmpty)
        _ = try await b.call("get_project")
    }

    @Test func callsGoToTheProjectNamed() async throws {
        let b = Bench(), other = TestEditor("Talk", Project(media: [b.video]))
        b.host.open.append(other)
        let add: JSONValue = ["project": "talk", "clips": [["media_id": .string(b.id(b.video.id))]]]
        try await b.call("add_clips", add)
        #expect(b.editor.sequence.isEmpty && !other.sequence.isEmpty)
        b.host.showing = nil
        #expect(await b.refusal("get_project")?.contains("Trip, Talk") == true)
    }

    @Test func aLongProjectIsReadInParts() async throws {
        let b = Bench(), media = b.video.id
        var project = b.editor.store.project
        project.sequences[0].videoTracks[0].clips = (0..<5000).map { Clip(mediaID: media, start: Rational($0), duration: Rational(1)) }
        b.editor.store.reset(to: project)
        let clock = ContinuousClock()
        var first: JSONValue = .null
        let took = try await clock.measure { first = try await b.call("get_project") }
        #expect(first["tracks"]!.array!.flatMap { $0["clips"]!.array! }.count == Outline.mostClips)
        #expect(first["left_out"]?.string?.contains("4600 more") == true && first["left_out"]?.string?.contains("from 400") == true)
        #expect(took < .milliseconds(500))
        let part = try await b.call("get_project", ["from": 4000, "to": 4010, "media": false, "tracks": ["V1"]])
        #expect(part["tracks"]!.array![0]["clips"]!.array!.count == 10 && part["media"] == nil)
        print("outline of 5,000 clips: \(took), \(first.text.utf8.count) bytes")
    }

    @Test func framesComeAsOneSheet() async throws {
        let b = Bench(), file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0, green: 0.5, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let to = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(to, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(to))
        b.editor.files[b.picture.id] = file
        try await b.call("add_clips", ["clips": [["media_id": .string(b.id(b.picture.id))]]])
        func size(_ data: Data) -> (Int, Int) {
            let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
            return (image.width, image.height)
        }
        let one = await b.agent.call("render_frame", [:])
        #expect(size(one.jpeg!) == (1024, 576))
        let four = await b.agent.call("render_frame", ["times": [0, 1, 2, 99]])
        #expect(size(four.jpeg!).0 <= 1030 && four.json["times"]!.array!.count == 4)
        #expect(four.json["times"]!.array!.last!.number! < 5)
        b.editor.missing = [b.picture.id]
        #expect(await b.refusal("render_frame") != nil)
    }

    @Test func anExportNeverReplacesAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func name(_ asked: URL?) throws -> String { try ThreadAgent.destination(asked, folder: folder, name: "Trip", ending: "mp4").lastPathComponent }
        #expect(try name(nil) == "Trip.mp4")
        try Data().write(to: folder.appending(path: "Trip.mp4"))
        #expect(try name(nil) == "Trip 2.mp4")
        #expect(try name(folder) == "Trip 2.mp4")
        #expect(try name(folder.appending(path: "Trip.mp4")) == "Trip 2.mp4")
        #expect(try name(folder.appending(path: "notes.txt")) == "notes.txt.mp4")
        #expect(throws: AgentError.self) { try name(folder.appending(path: "gone/x.mp4")) }
    }

    @Test func aLongExportAnswersAndGoesOn() async throws {
        let b = Bench()
        _ = try await b.placed()
        let reply = try await b.call("export", ["path": .string(NSTemporaryDirectory())])
        #expect(reply["export"]?["percent"]?.number == 50)
        #expect(await b.refusal("export")?.contains("already") == true)
        let status = try await b.call("get_status")
        #expect(status["projects"]?.array?[0]["export"]?["percent"]?.number == 50)
    }
}
