import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Inserting, ripple deleting, closing gaps, and pictures as stills.
@Suite struct InsertTests {
    func s(_ n: Int64) -> Rational { Rational(n) }
    let file = UUID()

    /// V1: A 0..10, B 10..16. A1: A's sound 0..10, linked. V2: T 12..14.
    func sequence() -> (EditSequence, a: UUID, b: UUID, aSound: UUID, title: UUID) {
        let link = UUID()
        let a = Clip(mediaID: file, start: s(0), duration: s(10), linkID: link)
        let aS = Clip(mediaID: file, start: s(0), duration: s(10), linkID: link)
        let b = Clip(mediaID: file, start: s(10), duration: s(6))
        let t = Clip(mediaID: file, start: s(12), duration: s(2))
        let seq = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a, b]), Track(name: "V2", clips: [t])],
                               audioTracks: [Track(name: "A1", clips: [aS])])
        return (seq, a.id, b.id, aS.id, t.id)
    }

    @Test func insertPushesEverythingLater() {
        var (seq, a, b, aS, t) = sequence()
        let new = Clip(mediaID: file, start: s(4), duration: s(3))
        seq.insert([(new, .video, 0)])
        // A is cut at 4 and its second half (and its sound's) moves to 7.
        let v1 = seq.videoTracks[0].clips
        #expect(v1.map(\.start) == [s(0), s(4), s(7), s(13)])
        #expect(seq.clip(a)?.duration == s(4))
        #expect(seq.clip(b)?.start == s(13))
        #expect(seq.clip(t)?.start == s(15))
        #expect(seq.clip(aS)?.duration == s(4))
        let a1 = seq.audioTracks[0].clips
        #expect(a1.count == 2)
        #expect(a1[1].start == s(7))
        #expect(a1[1].sourceStart == s(4))
        // The second halves are linked to each other, not to the first.
        #expect(v1[2].linkID != nil && v1[2].linkID == a1[1].linkID)
        #expect(v1[2].linkID != v1[0].linkID)
    }

    @Test func insertLeavesLockedTracksAlone() {
        var (seq, _, _, _, t) = sequence()
        seq.videoTracks[1].isLocked = true
        seq.insert([(Clip(mediaID: file, start: s(1), duration: s(2)), .video, 0)])
        #expect(seq.clip(t)?.start == s(12))
    }

    @Test func rippleDeleteClosesTheTime() {
        var (seq, a, b, aS, t) = sequence()
        seq.rippleDelete([a])
        #expect(seq.clip(a) == nil)
        #expect(seq.clip(aS) == nil)
        #expect(seq.clip(b)?.start == s(0))
        #expect(seq.clip(t)?.start == s(2))
    }

    @Test func rippleDeleteIsHeldByAClipThatStays() {
        var (seq, _, b, _, t) = sequence()
        // Deleting B (10..16): T at 12 stays (it starts inside B's time),
        // and nothing after 16 moves, as there is nothing there.
        seq.rippleDelete([b])
        #expect(seq.clip(t)?.start == s(12))
        // With a clip at 17 on V2, everything can come back only 3 seconds
        // (to T's end, 14), a clip at 20 on V1 included.
        var (seq2, _, b2, _, _) = sequence()
        let lateV2 = Clip(mediaID: file, start: s(17), duration: s(1))
        let lateV1 = Clip(mediaID: file, start: s(20), duration: s(1))
        seq2.videoTracks[1].clips.append(lateV2)
        seq2.videoTracks[0].clips.append(lateV1)
        seq2.rippleDelete([b2])
        #expect(seq2.clip(lateV2.id)?.start == s(14))
        #expect(seq2.clip(lateV1.id)?.start == s(17))
    }

    @Test func closingAGap() {
        var (seq, _, b, _, t) = sequence()
        seq.videoTracks[0].clips[1].start = s(12)   // B now 12..18, a gap 10..12
        #expect(seq.gap(at: s(11), .video, track: 0)! == (s(10), s(12)))
        seq.closeGap(at: s(11), .video, track: 0)
        #expect(seq.clip(b)?.start == s(10))
        // T on V2 started at 12, after the gap: it moves back too.
        #expect(seq.clip(t)?.start == s(10))
        #expect(seq.gap(at: s(5), .video, track: 0) == nil)
    }

    @Test func aPictureIsAStill() {
        let picture = MediaAsset(kind: .image, name: "Logo.png", storage: .linked(LinkedFile(path: "/tmp/Logo.png")), originalPath: "/tmp/Logo.png",
                                 fingerprint: MediaFingerprint(byteCount: 1, sampleHash: "x"),
                                 info: MediaInfo(duration: nil, pixelWidth: 800, pixelHeight: 600, frameRate: nil, colour: nil, audioChannels: nil, sampleRate: nil))
        let placed = Placement.clips(for: picture, at: s(3), videoTrack: 1, audioTrack: 0, rate: .fps25)
        #expect(placed.count == 1)
        #expect(placed[0].kind == .video)
        #expect(placed[0].track == 1)
        #expect(placed[0].clip.duration == Placement.stillLength)
        #expect(placed[0].clip.linkID == nil)
    }
}
