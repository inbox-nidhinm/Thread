import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Ripple, roll, slip, slide, J and L cuts, and markers.
@Suite struct TrimTests {
    let least = FrameRate.fps25.frameDuration
    func s(_ n: Int64) -> Rational { Rational(n) }

    let fileA = UUID(), fileB = UUID(), fileC = UUID()
    /// Every file is 20 seconds long.
    func length(_ id: UUID) -> Rational? { Rational(20) }

    /// V1: A 0..10 (file 5..15), B 10..16 (file 2..8), C 20..24.
    /// A1: A's and B's sound, linked, touching at 10; C's sound 20..24.
    func sequence() -> (EditSequence, a: UUID, b: UUID, c: UUID, aSound: UUID, bSound: UUID, cSound: UUID) {
        let la = UUID(), lb = UUID(), lc = UUID()
        let a = Clip(mediaID: fileA, start: s(0), sourceStart: s(5), duration: s(10), linkID: la)
        let b = Clip(mediaID: fileB, start: s(10), sourceStart: s(2), duration: s(6), linkID: lb)
        let c = Clip(mediaID: fileC, start: s(20), sourceStart: s(0), duration: s(4), linkID: lc)
        let aS = Clip(mediaID: fileA, start: s(0), sourceStart: s(5), duration: s(10), linkID: la)
        let bS = Clip(mediaID: fileB, start: s(10), sourceStart: s(2), duration: s(6), linkID: lb)
        let cS = Clip(mediaID: fileC, start: s(20), sourceStart: s(0), duration: s(4), linkID: lc)
        let seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a, b, c])],
                               audioTracks: [Track(name: "A1", clips: [aS, bS, cS])])
        return (seq, a.id, b.id, c.id, aS.id, bS.id, cS.id)
    }

    @Test func rippleEndMovesEverythingAfter() {
        var (seq, a, b, c, aS, bS, cS) = sequence()
        seq.ripple(a, .end, by: s(-2), least: least, length: length)
        #expect(seq.clip(a)?.end == s(8))
        #expect(seq.clip(aS)?.end == s(8))
        #expect(seq.clip(b)?.start == s(8))
        #expect(seq.clip(bS)?.start == s(8))
        #expect(seq.clip(c)?.start == s(18))
        #expect(seq.clip(cS)?.start == s(18))
        // Its file has 5 seconds left after 15: lengthening holds there.
        seq.ripple(a, .end, by: s(100), least: least, length: length)
        #expect(seq.clip(a)?.end == s(15))
        #expect(seq.clip(b)?.start == s(15))
    }

    @Test func rippleStartKeepsTheClipInPlace() {
        var (seq, a, b, _, _, _, _) = sequence()
        seq.ripple(a, .start, by: s(3), least: least, length: length)
        let clip = seq.clip(a)!
        #expect(clip.start == s(0))
        #expect(clip.sourceStart == s(8))
        #expect(clip.duration == s(7))
        #expect(seq.clip(b)?.start == s(7))
        // Back to the file's start: 8 seconds more at most.
        seq.ripple(a, .start, by: s(-100), least: least, length: length)
        #expect(seq.clip(a)?.sourceStart == .zero)
        #expect(seq.clip(a)?.duration == s(15))
        #expect(seq.clip(b)?.start == s(15))
    }

    @Test func rippleIsHeldByAClipThatStays() {
        var (seq, a, b, _, _, _, _) = sequence()
        // V2 holds a clip from 9 to 12, which does not move (it starts
        // before A's end), and one at 13, which does.
        let x = Clip(mediaID: fileC, start: s(9), duration: s(3))
        let y = Clip(mediaID: fileC, start: s(13), duration: s(1))
        seq.videoTracks.append(Track(name: "V2", clips: [x, y]))
        seq.ripple(a, .end, by: s(-5), least: least, length: length)
        // y may come back only to 12.
        #expect(seq.clip(y.id)?.start == s(12))
        #expect(seq.clip(a)?.end == s(9))
        #expect(seq.clip(b)?.start == s(9))
        #expect(seq.clip(x.id)?.start == s(9))
    }

    @Test func rollMovesOnlyTheCut() {
        var (seq, a, b, c, aS, bS, _) = sequence()
        seq.roll(a, by: s(2), least: least, length: length)
        #expect(seq.clip(a)?.end == s(12))
        #expect(seq.clip(b)?.start == s(12))
        #expect(seq.clip(b)?.sourceStart == s(4))
        #expect(seq.clip(b)?.end == s(16))
        #expect(seq.clip(aS)?.end == s(12))
        #expect(seq.clip(bS)?.start == s(12))
        #expect(seq.clip(c)?.start == s(20))
        // B's file starts 4 seconds back: the cut can go back to 8 at most.
        seq.roll(a, by: s(-100), least: least, length: length)
        #expect(seq.clip(b)?.sourceStart == .zero)
        #expect(seq.clip(a)?.end == s(8))
    }

    @Test func rollTakesTheSoundOfTheClipAfter() {
        // A silent clip (no sound) touching a clip with sound: rolling the
        // cut moves the sound's start with the picture's.
        let silent = Clip(mediaID: fileA, start: s(0), sourceStart: s(0), duration: s(6))
        let link = UUID()
        let picture = Clip(mediaID: fileB, start: s(6), sourceStart: s(4), duration: s(8), linkID: link)
        let sound = Clip(mediaID: fileB, start: s(6), sourceStart: s(4), duration: s(8), linkID: link)
        var seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [silent, picture])],
                               audioTracks: [Track(name: "A1", clips: [sound])])
        seq.roll(silent.id, by: s(-1), least: least, length: length)
        #expect(seq.clip(picture.id)?.start == s(5))
        #expect(seq.clip(sound.id)?.start == s(5))
        #expect(seq.clip(sound.id)?.sourceStart == s(3))
    }

    @Test func slideTakesTheSoundOfTheClipGivingWay() {
        let silent = Clip(mediaID: fileA, start: s(0), sourceStart: s(0), duration: s(6))
        let link = UUID()
        let picture = Clip(mediaID: fileB, start: s(6), sourceStart: s(4), duration: s(8), linkID: link)
        let sound = Clip(mediaID: fileB, start: s(6), sourceStart: s(4), duration: s(8), linkID: link)
        var seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [silent, picture])],
                               audioTracks: [Track(name: "A1", clips: [sound])])
        seq.slide(silent.id, by: s(1), least: least, length: length)
        #expect(seq.clip(silent.id)?.start == s(1))
        #expect(seq.clip(picture.id)?.start == s(7))
        #expect(seq.clip(sound.id)?.start == s(7))
        #expect(seq.clip(sound.id)?.sourceStart == s(5))
    }

    @Test func trimsWorkWithFineTimes() {
        // Times in 90,000ths of a second, as files give them, once
        // overflowed the trim's limits.
        let fine = Rational(9_000_000, 90_000)
        let clip = Clip(mediaID: fileA, start: .zero, sourceStart: .zero, duration: fine)
        var seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [clip])], audioTracks: [])
        seq.trim(clip.id, .end, by: Rational(-90_000, 90_000), least: least) { _ in Rational(18_000_000, 90_000) }
        #expect(seq.clip(clip.id)?.duration == s(99))
        seq.ripple(clip.id, .end, by: Rational(45_000, 90_000), least: least) { _ in Rational(18_000_000, 90_000) }
        #expect(seq.clip(clip.id)?.duration == Rational(199, 2))
    }

    @Test func anLCutRollsOnlyTheSound() {
        var (seq, a, b, _, aS, bS, _) = sequence()
        seq.roll(aS, by: s(1), least: least, alone: true, length: length)
        #expect(seq.clip(aS)?.end == s(11))
        #expect(seq.clip(bS)?.start == s(11))
        #expect(seq.clip(a)?.end == s(10))
        #expect(seq.clip(b)?.start == s(10))
        // Still linked.
        #expect(seq.withLinked([a]).contains(aS))
    }

    @Test func aJCutTrimsOnlyTheSound() {
        var (seq, a, b, _, aS, bS, _) = sequence()
        // Make room, then bring B's sound in a second early.
        seq.trim(aS, .end, by: s(-1), least: least, alone: true, length: length)
        seq.trim(bS, .start, by: s(-1), least: least, alone: true, length: length)
        #expect(seq.clip(bS)?.start == s(9))
        #expect(seq.clip(b)?.start == s(10))
        #expect(seq.clip(a)?.end == s(10))
    }

    @Test func slipKeepsPlaceAndLength() {
        var (seq, _, b, _, _, bS, _) = sequence()
        seq.slip(b, by: s(3), length: length)
        #expect(seq.clip(b)?.start == s(10))
        #expect(seq.clip(b)?.duration == s(6))
        #expect(seq.clip(b)?.sourceStart == s(5))
        #expect(seq.clip(bS)?.sourceStart == s(5))
        // The file is 20 long: the clip's 6 seconds can start at 14 at most.
        seq.slip(b, by: s(100), length: length)
        #expect(seq.clip(b)?.sourceStart == s(14))
        seq.slip(b, by: s(-100), length: length)
        #expect(seq.clip(b)?.sourceStart == .zero)
    }

    @Test func slideMovesTheClipAndTheNeighboursGiveWay() {
        var (seq, a, b, c, _, _, _) = sequence()
        // B touches A; after B there is a gap to C at 20.
        seq.slide(b, by: s(-2), least: least, length: length)
        #expect(seq.clip(b)?.start == s(8))
        #expect(seq.clip(b)?.sourceStart == s(2))
        #expect(seq.clip(a)?.end == s(8))
        // Forwards, A lengthens; held by the gap before C (C starts at 20,
        // B ends at 14 now: 6 seconds) and by A's file (5 seconds left
        // after 15, A now ends at file 13: 7 seconds).
        seq.slide(b, by: s(100), least: least, length: length)
        #expect(seq.clip(b)?.end == s(20))
        #expect(seq.clip(a)?.end == s(14))
        #expect(seq.clip(c)?.start == s(20))
    }

    @Test func slideIntoATouchingClipShortensIt() {
        var (seq, _, b, c, _, _, _) = sequence()
        seq.slide(b, by: s(4), least: least, length: length)
        #expect(seq.clip(b)?.end == s(20))
        // Now C touches B: sliding on shortens C from its head.
        seq.slide(b, by: s(1), least: least, length: length)
        #expect(seq.clip(c)?.start == s(21))
        #expect(seq.clip(c)?.sourceStart == s(1))
        #expect(seq.clip(c)?.duration == s(3))
    }

    @Test func markersKeepTimeOrder() {
        var (seq, _, _, _, _, _, _) = sequence()
        let m1 = Marker(time: s(5), name: "Intro")
        let m2 = Marker(time: s(2))
        seq.addMarker(m1)
        seq.addMarker(m2)
        #expect(seq.markers.map(\.id) == [m2.id, m1.id])
        seq.moveMarker(m2.id, to: s(9))
        #expect(seq.markers.map(\.id) == [m1.id, m2.id])
        seq.renameMarker(m2.id, to: "End")
        #expect(seq.markers.last?.name == "End")
        seq.removeMarkers([m1.id])
        #expect(seq.markers.count == 1)
    }

    @Test func oldFilesHaveNoMarkers() throws {
        let (seq, _, _, _, _, _, _) = sequence()
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(seq)) as! [String: Any]
        json.removeValue(forKey: "markers")
        let back = try JSONDecoder().decode(EditSequence.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(back.markers.isEmpty)
        #expect(back.videoTracks == seq.videoTracks)
    }
}
