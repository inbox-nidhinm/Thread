import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Command-D and Option-drag.
@Suite struct DuplicateTests {
    func s(_ n: Int64) -> Rational { Rational(n) }
    let file = UUID()

    func clip(_ start: Int64, _ length: Int64, link: UUID? = nil) -> Clip {
        Clip(mediaID: file, start: s(start), duration: s(length), linkID: link)
    }

    /// V1: A 0..10 with its sound on A1, linked. V2 and A2 empty.
    func pair() -> (EditSequence, picture: Clip, sound: Clip) {
        let link = UUID()
        let a = clip(0, 10, link: link), aS = clip(0, 10, link: link)
        return (EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a]), Track(name: "V2")],
                             audioTracks: [Track(name: "A1", clips: [aS]), Track(name: "A2")]), a, aS)
    }

    func beside(_ seq: EditSequence, _ ids: Set<UUID>) -> [ClipCopy] { seq.besideOriginals(seq.copies(of: ids)) }

    // MARK: Command-D

    @Test func theCopyGoesRightAfterTheOriginal() {
        var (seq, a, aS) = pair()
        let copies = beside(seq, [a.id])
        #expect(copies.map(\.track) == [0, 0])
        #expect(copies.allSatisfy { $0.clip.start == s(10) && $0.clip.duration == s(10) })
        // Linked to each other, not to the originals, each a clip of its own.
        #expect(copies[0].clip.linkID == copies[1].clip.linkID)
        #expect(copies[0].clip.linkID != nil && copies[0].clip.linkID != a.linkID)
        seq.add(copies)
        #expect(Set(seq.allClips.map(\.id)).count == 4)
        #expect(seq.clip(a.id) == a)
        #expect(seq.clip(aS.id) == aS)
        #expect(seq.videoTracks.count == 2 && seq.audioTracks.count == 2)
    }

    @Test func aClipNextToItSendsTheCopyToTheTrackAbove() {
        var (seq, a, _) = pair()
        let next = clip(10, 5)
        seq.videoTracks[0].clips.append(next)
        let copies = beside(seq, [a.id])
        // Only the picture has no room: its sound stays on A1.
        #expect(copies.map(\.track) == [1, 0])
        #expect(copies.allSatisfy { $0.clip.start == s(10) })
        seq.add(copies)
        #expect(seq.clip(next.id) == next)
    }

    @Test func aGapTooShortIsNoRoom() {
        var (seq, a, _) = pair()
        seq.videoTracks[0].clips.append(clip(19, 5))
        #expect(beside(seq, [a.id])[0].track == 1)
        seq.videoTracks[0].clips[1].start = s(20)
        #expect(beside(seq, [a.id])[0].track == 0)
    }

    @Test func fullTracksMakeANewOne() {
        var (seq, a, _) = pair()
        seq.videoTracks[0].clips.append(clip(10, 5))
        seq.videoTracks[1].clips.append(clip(12, 5))
        seq.audioTracks[0].clips.append(clip(10, 5))
        seq.audioTracks[1].clips.append(clip(12, 5))
        let before = seq.allClips
        let copies = beside(seq, [a.id])
        #expect(copies.map(\.track) == [2, 2])
        seq.add(copies)
        #expect(seq.videoTracks.map(\.name) == ["V1", "V2", "V3"])
        #expect(seq.audioTracks.map(\.name) == ["A1", "A2", "A3"])
        for clip in before { #expect(seq.clip(clip.id) == clip) }
    }

    @Test func lockedTracksAreSkipped() {
        var (seq, a, _) = pair()
        seq.videoTracks[0].isLocked = true
        #expect(beside(seq, [a.id]).map(\.track) == [1, 0])
        seq.videoTracks[1].isLocked = true
        #expect(beside(seq, [a.id]).map(\.track) == [2, 0])
    }

    @Test func severalClipsGoAsOneRun() {
        let a = clip(0, 4), b = clip(4, 6), title = clip(2, 3)
        var seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a, b]), Track(name: "V2", clips: [title])])
        let copies = beside(seq, [a.id, b.id, title.id])
        #expect(copies.map(\.clip.start) == [s(10), s(14), s(12)])
        #expect(copies.map(\.track) == [0, 0, 1])
        // Without room for one of them, all go up together.
        seq.videoTracks[1].clips.append(clip(12, 1))
        #expect(beside(seq, [a.id, b.id, title.id]).map(\.track) == [2, 2, 3])
    }

    @Test func everythingSetOnTheClipComesAlong() {
        var (seq, a, _) = pair()
        seq.videoTracks[0].clips[0].speed = Rational(1, 2)
        seq.videoTracks[0].clips[0].isReversed = true
        seq.videoTracks[0].clips[0].typedDuration = s(10)
        seq.videoTracks[0].clips[0].sourceStart = s(3)
        seq.videoTracks[0].clips[0].transform.opacity = 0.5
        seq.audioTracks[0].clips[0].volume = 0.4
        let copies = beside(seq, [a.id])
        #expect(copies[0].clip.speed == Rational(1, 2) && copies[0].clip.isReversed && copies[0].clip.sourceStart == s(3))
        #expect(copies[0].clip.hasTypedDuration)
        #expect(copies[0].clip.transform.opacity == 0.5)
        #expect(copies[1].clip.volume == 0.4)
    }

    @Test func transitionsComeAlongWithBothTheirClips() {
        var a = clip(0, 4), b = clip(4, 6)
        a.transitionIn = Transition()
        b.transitionIn = Transition(kind: .wipe)
        let seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a, b])])
        // The cut's is left behind without the clip before it; a fade is kept.
        #expect(seq.copies(of: [b.id])[0].clip.transitionIn == nil)
        #expect(seq.copies(of: [a.id])[0].clip.transitionIn?.kind == .crossDissolve)
        let both = seq.copies(of: [a.id, b.id])
        #expect(both[1].clip.transitionIn?.kind == .wipe)
        #expect(both[1].clip.transitionIn?.id != b.transitionIn?.id)
    }

    // MARK: Option-drag

    @Test func aDropAlongTheTrackOverwritesAsAMoveDoes() {
        var (seq, a, aS) = pair()
        let next = clip(20, 10)
        seq.videoTracks[0].clips.append(next)
        let landing = seq.dropped(seq.copies(of: [a.id]), by: s(15), .video, tracks: 0)
        #expect(landing.map(\.track) == [0, 0])
        seq.add(landing)
        #expect(seq.clip(a.id) == a && seq.clip(aS.id) == aS)
        #expect(seq.clip(next.id)?.start == s(25))
    }

    @Test func aDropStraightUpLeavesTheOriginalsSoundAlone() {
        var (seq, a, aS) = pair()
        let landing = seq.dropped(seq.copies(of: [a.id]), by: .zero, .video, tracks: 1)
        #expect(landing.map(\.track) == [1, 1])
        seq.add(landing)
        #expect(seq.clip(a.id) == a && seq.clip(aS.id) == aS)
    }

    @Test func aDropIsHeldToZeroAndTheTracks() {
        var (seq, _, _) = pair()
        let late = clip(20, 5)
        seq.videoTracks[0].clips.append(late)
        let landing = seq.dropped(seq.copies(of: [late.id]), by: s(-50), .video, tracks: 9)
        #expect(landing[0].clip.start == .zero)
        #expect(landing[0].track == 1)
    }

    @Test func nothingLandsOnTheOriginalsOrALockedTrack() {
        var (seq, a, _) = pair()
        #expect(seq.dropped(seq.copies(of: [a.id]), by: .zero, .video, tracks: 0).isEmpty)
        seq.videoTracks[1].isLocked = true
        #expect(seq.dropped(seq.copies(of: [a.id]), by: s(20), .video, tracks: 1).isEmpty)
        // The sound's own track locked: it finds another.
        seq.videoTracks[1].isLocked = false
        seq.audioTracks[0].isLocked = true
        #expect(seq.dropped(seq.copies(of: [a.id]), by: s(20), .video, tracks: 0).map(\.track) == [0, 1])
    }

    // MARK: Undo

    @MainActor @Test func duplicatingIsOneUndoStep() {
        let (seq, a, _) = pair()
        var project = Project()
        project.sequences = [seq]
        let store = ProjectStore(project: project)
        store.perform(.sequence(seq.id, .duplicate(beside(seq, [a.id]))))
        #expect(store.project.sequences[0].allClips.count == 4)
        #expect(store.undoManager.undoActionName == "Duplicate Clip")
        store.undoManager.undo()
        #expect(store.project.sequences[0] == seq)
    }
}
