import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Tracks added by a drag past the last one, and empty ones going.
@Suite struct EmptyTrackTests {
    func s(_ n: Int64) -> Rational { Rational(n) }
    let file = UUID()

    func clip(_ start: Int64, link: UUID? = nil) -> Clip { Clip(mediaID: file, start: s(start), duration: s(5), linkID: link) }

    /// Video tracks with these clips on them, V1 first, and A1 and A2 empty.
    func sequence(_ rows: [[Clip]]) -> EditSequence {
        EditSequence(name: "S", videoTracks: rows.enumerated().map { Track(name: "V\($0 + 1)", clips: $1) })
    }

    func apply(_ change: SequenceChange, to seq: EditSequence) -> EditSequence {
        var project = Project()
        project.sequences = [seq]
        EditorCommand.sequence(seq.id, change).apply(to: &project)
        return project.sequences[0]
    }

    @Test func aMovePastTheLastTrackAddsOne() {
        let a = clip(0), under = clip(0)
        let seq = sequence([[under], [a]])
        let moved = apply(.move([a.id], by: s(2), videoTracks: 1, audioTracks: 0, addingTracks: true), to: seq)
        #expect(moved.videoTracks.map(\.name) == ["V1", "V2", "V3"])
        #expect(moved.place(of: a.id)?.track == 2)
        #expect(moved.clip(a.id)?.start == s(2))
        // V2 is left empty and stays.
        #expect(moved.videoTracks[1].clips.isEmpty)
        // Not asked to add, it is held to the tracks there are.
        #expect(apply(.move([a.id], by: s(2), videoTracks: 1, audioTracks: 0), to: seq).videoTracks.count == 2)
    }

    @Test func soundPastTheLastTrackAddsOneAndLeavesThePicture() {
        let link = UUID()
        let a = clip(0, link: link), aS = clip(0, link: link)
        var seq = sequence([[a], []])
        seq.audioTracks[1].clips = [aS]
        let moved = apply(.move([aS.id], by: .zero, videoTracks: 0, audioTracks: 1, addingTracks: true), to: seq)
        #expect(moved.audioTracks.map(\.name) == ["A1", "A2", "A3"])
        #expect(moved.place(of: aS.id)?.track == 2)
        #expect(moved.place(of: a.id)?.track == 0)
    }

    @Test func aTrackAboveTwoGoesWithItsLastClip() {
        let a = clip(0), b = clip(0), top = clip(0)
        let seq = sequence([[a], [], [b], [top]])
        let gone = apply(.remove([top.id]), to: seq)
        #expect(gone.videoTracks.map(\.name) == ["V1", "V2", "V3"])
        // One in the middle goes too, and the ones over it are numbered anew.
        let middle = apply(.remove([b.id]), to: seq)
        #expect(middle.videoTracks.map(\.name) == ["V1", "V2", "V3"])
        #expect(middle.place(of: top.id)?.track == 2)
        // Moved off it, the same.
        let moved = apply(.move([top.id], by: .zero, videoTracks: -2, audioTracks: 0), to: seq)
        #expect(moved.videoTracks.count == 3)
        #expect(moved.place(of: top.id)?.track == 1)
    }

    @Test func theFirstTwoStay() {
        let a = clip(0), b = clip(0)
        let seq = sequence([[a], [b]])
        let empty = apply(.remove([a.id, b.id]), to: seq)
        #expect(empty.videoTracks.count == 2 && empty.audioTracks.count == 2)
    }

    @Test func anAddedTrackWaitsForAClip() {
        let a = clip(0), b = clip(10)
        var seq = apply(.addTrack(.video), to: sequence([[a, b], []]))
        #expect(seq.videoTracks.count == 3)
        #expect(seq.hasEmptyTracks)
        // Other edits leave it.
        seq = apply(.remove([a.id]), to: seq)
        #expect(seq.videoTracks.count == 3)
        #expect(apply(.removeEmptyTracks, to: seq).videoTracks.count == 2)
        seq.videoTracks[2].isLocked = true
        #expect(!seq.hasEmptyTracks)
        #expect(apply(.removeEmptyTracks, to: seq).videoTracks.count == 3)
    }

    @Test func removingMediaTakesItsTracks() {
        var project = Project()
        project.sequences = [sequence([[], [], [clip(0)]])]
        EditorCommand.removeMedia([file]).apply(to: &project)
        #expect(project.sequences[0].videoTracks.count == 2)
    }

    @Test func aClipIsNeverLostOnALockedTrack() {
        let a = clip(0)
        var seq = sequence([[a], []])
        seq.videoTracks[1].isLocked = true
        let moved = apply(.move([a.id], by: s(3), videoTracks: 1, audioTracks: 0), to: seq)
        #expect(moved.place(of: a.id)?.track == 0)
        #expect(moved.clip(a.id)?.start == s(3))
        // Past it, onto a new one, is fine.
        #expect(apply(.move([a.id], by: .zero, videoTracks: 2, audioTracks: 0, addingTracks: true), to: seq).place(of: a.id)?.track == 2)
    }

    @MainActor @Test func undoBringsTheTrackBack() {
        let top = clip(0)
        let seq = sequence([[], [], [top]])
        var project = Project()
        project.sequences = [seq]
        let store = ProjectStore(project: project)
        store.perform(.sequence(seq.id, .remove([top.id])))
        #expect(store.project.sequences[0].videoTracks.count == 2)
        store.undoManager.undo()
        #expect(store.project.sequences[0] == seq)
    }
}
