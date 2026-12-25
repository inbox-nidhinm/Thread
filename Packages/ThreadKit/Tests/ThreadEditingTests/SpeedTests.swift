import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Speed, reversing, freeze frames and transitions in the model.
@Suite struct SpeedTests {
    let rate = FrameRate.fps25
    var frame: Rational { rate.frameDuration }
    func s(_ n: Int64) -> Rational { Rational(n) }
    let fileA = UUID(), fileB = UUID()
    func length(_ id: UUID) -> Rational? { Rational(20) }

    /// V1: A 0..10 (file 5..15), B 10..16 (file 2..8). A1: their sound.
    func sequence() -> (EditSequence, a: UUID, b: UUID, aS: UUID, bS: UUID) {
        let la = UUID(), lb = UUID()
        let a = Clip(mediaID: fileA, start: s(0), sourceStart: s(5), duration: s(10), linkID: la)
        let b = Clip(mediaID: fileB, start: s(10), sourceStart: s(2), duration: s(6), linkID: lb)
        let aS = Clip(mediaID: fileA, start: s(0), sourceStart: s(5), duration: s(10), linkID: la)
        let bS = Clip(mediaID: fileB, start: s(10), sourceStart: s(2), duration: s(6), linkID: lb)
        return (EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a, b])], audioTracks: [Track(name: "A1", clips: [aS, bS])]),
                a.id, b.id, aS.id, bS.id)
    }

    @Test func slowerPushesWhatFollowsLater() {
        var (seq, a, b, aS, bS) = sequence()
        seq.setSpeed([a], Rational(1, 2), rate: rate)
        #expect(seq.clip(a)?.duration == s(20))
        #expect(seq.clip(a)?.sourceLength == s(10))
        #expect(seq.clip(aS)?.speed == Rational(1, 2))
        #expect(seq.clip(aS)?.duration == s(20))
        #expect(seq.clip(b)?.start == s(20))
        #expect(seq.clip(bS)?.start == s(20))
    }

    @Test func fasterPullsWhatFollowsBack() {
        var (seq, a, b, _, _) = sequence()
        seq.setSpeed([a], s(2), rate: rate)
        #expect(seq.clip(a)?.duration == s(5))
        #expect(seq.clip(a)?.sourceStart == s(5))
        #expect(seq.clip(b)?.start == s(5))
    }

    @Test func aTypedLengthSetsTheSpeed() {
        var (seq, a, b, aS, bS) = sequence()
        #expect(seq.clip(a)?.hasTypedDuration == false)
        seq.setDuration([a], s(4), rate: rate)
        #expect(seq.clip(a)?.duration == s(4) && seq.clip(aS)?.duration == s(4))
        #expect(seq.clip(a)?.speed == Rational(5, 2) && seq.clip(aS)?.speed == Rational(5, 2))
        #expect(seq.clip(a)?.sourceLength == s(10))
        #expect(seq.clip(b)?.start == s(4) && seq.clip(bS)?.start == s(4))
        #expect(seq.clip(a)?.hasTypedDuration == true && seq.clip(aS)?.hasTypedDuration == true)
        // An odd length is kept to the frame, and back again loses nothing.
        seq.setDuration([a], frame * s(77), rate: rate)
        #expect(seq.clip(a)?.duration == frame * s(77))
        seq.setDuration([a], s(10), rate: rate)
        #expect(seq.clip(a)?.speed == s(1))
    }

    @Test func aLengthCountsAsTypedUntilSomethingElseChangesIt() throws {
        var (seq, a, _, aS, _) = sequence()
        seq.setDuration([a], s(20), rate: rate)
        let saved = try JSONDecoder().decode(EditSequence.self, from: JSONEncoder().encode(seq))
        #expect(saved.clip(a)?.hasTypedDuration == true)
        var trimmed = seq
        trimmed.trim(a, .end, by: s(-1), least: frame, length: length)
        #expect(trimmed.clip(a)?.hasTypedDuration == false)
        seq.setSpeed([a], s(1), rate: rate)
        #expect(seq.clip(a)?.duration == s(10))
        #expect(seq.clip(a)?.typedDuration == nil && seq.clip(aS)?.typedDuration == nil)
    }

    @Test func aLengthOutOfReachIsNotOffered() {
        let (seq, a, _, _, _) = sequence()
        #expect(seq.clip(a)?.speed(lasting: s(1)) == s(10))
        #expect(seq.clip(a)?.speed(lasting: s(1) - frame) == nil)
        #expect(seq.clip(a)?.speed(lasting: s(1000)) == Rational(1, 100))
        #expect(seq.clip(a)?.speed(lasting: s(1001)) == nil)
    }

    @Test func clipsOfSeveralLengthsEachTakeTheTypedOne() {
        var (seq, a, b, _, _) = sequence()
        seq.setDuration([a, b], s(5), rate: rate)
        #expect(seq.clip(a)?.speed == s(2) && seq.clip(b)?.speed == Rational(6, 5))
        #expect(seq.clip(b)?.start == s(5) && seq.clip(b)?.duration == s(5))
    }

    @Test func speedShowsTheRightFootage() {
        var clip = Clip(mediaID: fileA, start: s(10), sourceStart: s(4), duration: s(6), speed: s(2))
        #expect(clip.sourceTime(at: s(11), frame: frame) == s(6))
        #expect(clip.sourceEnd == s(16))
        clip.isReversed = true
        // The first frame of a reversed clip is its footage's last.
        #expect(clip.sourceTime(at: s(10), frame: frame) == s(16) - frame * s(2))
        #expect(clip.sourceTime(at: s(16) - frame, frame: frame) == s(4))
    }

    @Test func aReversedClipCutInTwoKeepsItsFootage() {
        var (seq, a, _, _, _) = sequence()
        seq.setReversed([a], true)
        seq.split([a], at: s(4))
        let clips = seq.videoTracks[0].clips
        // First half: the later footage, 11..15, played backwards.
        #expect(clips[0].sourceStart == s(11) && clips[0].duration == s(4) && clips[0].isReversed)
        #expect(clips[1].sourceStart == s(5) && clips[1].duration == s(6) && clips[1].isReversed)
        #expect(clips[0].sourceTime(at: s(4) - frame, frame: frame) == s(11))
        #expect(clips[1].sourceTime(at: s(4), frame: frame) == s(11) - frame)
    }

    @Test func trimsAtSpeedRespectTheFile() {
        var (seq, a, b, aS, bS) = sequence()
        seq.remove([b, bS])
        seq.setSpeed([a], s(2), rate: rate)
        // 5 seconds of file left after 15: 2.5 seconds at double speed.
        seq.trim(a, .end, by: s(100), least: frame, length: length)
        #expect(seq.clip(a)?.duration == Rational(15, 2))
        #expect(seq.clip(a)?.sourceEnd == s(20))
        // The head: 5 seconds of file before 5, 2.5 seconds at double speed.
        seq.ripple(aS, .start, by: s(-100), least: frame, length: length)
        #expect(seq.clip(aS)?.sourceStart == .zero)
        #expect(seq.clip(aS)?.duration == s(10))
    }

    @Test func freezeFrameInsertsATwoSecondHold() {
        var (seq, a, b, aS, _) = sequence()
        let freeze = seq.freezeFrame(a, at: s(4), rate: rate)
        let clip = seq.clip(freeze!)!
        #expect(clip.isFreeze && clip.start == s(4) && clip.duration == s(2) && clip.sourceStart == s(9))
        // Everything from the playhead on moved 2 seconds later, sound too.
        #expect(seq.clip(a)?.end == s(4))
        #expect(seq.clip(b)?.start == s(12))
        #expect(seq.clip(aS)?.end == s(4))
        #expect(seq.audioTracks[0].clips.contains { $0.start == s(6) })
        #expect(seq.duration == s(18))
    }

    @Test func aTransitionAtACutIsCentredOnIt() {
        var (seq, a, b, _, _) = sequence()
        seq.addTransition(Transition(), at: a, .end)
        // An end touching a clip goes to that clip's start.
        #expect(seq.clip(b)?.transitionIn != nil)
        #expect(seq.clip(a)?.transitionOut == nil)
        let placed = seq.videoTracks[0].placedTransitions
        #expect(placed.count == 1)
        #expect(placed[0].range == Rational(19, 2)..<Rational(21, 2))
        #expect(placed[0].outgoing?.id == a && placed[0].incoming?.id == b)
        #expect(placed[0].progress(at: s(10)) == 0.5)
    }

    @Test func aLoneEdgeFadesInsideTheClip() {
        var (seq, a, b, _, _) = sequence()
        seq.addTransition(Transition(duration: s(2)), at: a, .start)
        seq.addTransition(Transition(), at: b, .end)
        let placed = seq.videoTracks[0].placedTransitions
        #expect(placed.map(\.range) == [s(0)..<s(2), s(15)..<s(16)])
        #expect(placed[0].outgoing == nil && placed[1].incoming == nil)
    }

    @Test func aDroppedTransitionGoesToTheNearerEdge() {
        var (seq, a, b, aS, _) = sequence()
        let wipe = Transition(kind: .wipe)
        #expect(seq.droppedTransition(wipe, on: a, at: s(2))?.edge == .start)
        #expect(seq.droppedTransition(wipe, on: a, at: s(8))?.edge == .end)
        #expect(seq.droppedTransition(wipe, on: a, at: s(8))?.transition == wipe)
        // Not on sound.
        #expect(seq.droppedTransition(wipe, on: aS, at: s(2)) == nil)
        // From either side of a cut with one already, it changes kind alone.
        let there = Transition(duration: s(3), colour: "#FFFFFF")
        seq.addTransition(there, at: b, .start)
        for (clip, time) in [(a, s(8)), (b, s(11))] {
            let dropped = seq.droppedTransition(wipe, on: clip, at: time)?.transition
            #expect(dropped?.id == there.id && dropped?.duration == s(3) && dropped?.colour == "#FFFFFF" && dropped?.kind == .wipe)
        }
        // The clips' other edges are still free.
        #expect(seq.droppedTransition(wipe, on: b, at: s(15))?.transition == wipe)
        seq.videoTracks[0].isLocked = true
        #expect(seq.droppedTransition(wipe, on: a, at: s(2)) == nil)
    }

    @Test func transitionsSurviveSavingAndSplitting() throws {
        var (seq, a, b, _, _) = sequence()
        seq.addTransition(Transition(kind: .wipe, direction: .up), at: b, .start)
        seq.addTransition(Transition(kind: .dipToColour, colour: "#FFFFFF"), at: b, .end)
        seq.setSpeed([a], Rational(1, 2), rate: rate)
        seq.setReversed([a], true)
        let read = try JSONDecoder().decode(EditSequence.self, from: JSONEncoder().encode(seq))
        #expect(read == seq)
        // Cut in two, the first half keeps the start's transition, the
        // second the end's.
        let bStart = seq.clip(b)!.start
        seq.split([b], at: bStart + s(2))
        let halves = seq.videoTracks[0].clips.filter { $0.mediaID == fileB }
        #expect(halves[0].transitionIn?.kind == .wipe && halves[0].transitionOut == nil)
        #expect(halves[1].transitionIn == nil && halves[1].transitionOut?.kind == .dipToColour)
        #expect(Transition(colour: "#FFFFFF").rgb == (1, 1, 1))
    }

    @Test func oldFilesReadAsNormalSpeed() throws {
        let json = #"{"id":"\#(UUID())","mediaID":"\#(UUID())","start":"0","sourceStart":"0","duration":"5"}"#
        let clip = try JSONDecoder().decode(Clip.self, from: Data(json.utf8))
        let made = Clip(mediaID: UUID(), start: .zero, duration: s(5))
        let written = String(decoding: try JSONEncoder().encode(made), as: UTF8.self)
        #expect(!written.contains("speed") && !written.contains("reversed") && !written.contains("transition"))
        #expect(clip.speed == s(1) && !clip.isReversed && clip.transitionIn == nil)
    }

    @Test func throughTheStore() {
        let (seq, a, b, _, _) = sequence()
        var changed = seq
        SequenceChange.setSpeed([a], Rational(1, 2)).apply(to: &changed, media: [])
        #expect(changed.clip(b)?.start == s(20))
        SequenceChange.addTransitions([TransitionPlacement(Transition(), clip: b, edge: .start)]).apply(to: &changed, media: [])
        let id = changed.clip(b)!.transitionIn!.id
        SequenceChange.updateTransition(Transition(id: id, kind: .wipe)).apply(to: &changed, media: [])
        #expect(changed.clip(b)?.transitionIn?.kind == .wipe)
        SequenceChange.removeTransitions([id]).apply(to: &changed, media: [])
        #expect(changed.clip(b)?.transitionIn == nil)
        #expect(SequenceChange.freezeFrame(a, at: .zero).actionName == "Freeze Frame")
    }
}
