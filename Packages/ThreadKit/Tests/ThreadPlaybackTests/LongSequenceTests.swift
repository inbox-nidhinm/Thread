import Foundation
import Testing
import ThreadModel
@testable import ThreadPlayback

/// The quick ways through a long sequence give what the plain ones do, which
/// are written out here.
struct LongSequenceTests {
    /// A repeatable run of numbers.
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Linked and lone clips over a few tracks, touching or with gaps, some
    /// with transitions, freezes, other speeds, muted and locked tracks.
    static func sequence(_ count: Int, seed: UInt64, media: Int = 4) -> EditSequence {
        var dice = Dice(state: seed)
        let files = (0..<media).map { _ in UUID() }
        var video = [Track(name: "V1"), Track(name: "V2", isLocked: Int.random(in: 0..<4, using: &dice) == 0)]
        var audio = [Track(name: "A1"), Track(name: "A2", isMuted: Int.random(in: 0..<3, using: &dice) == 0)]
        var at = Rational.zero
        for i in 0..<count {
            let length = Rational(Int64.random(in: 1...8, using: &dice)), file = files.randomElement(using: &dice)!
            let link: UUID? = Int.random(in: 0..<4, using: &dice) == 0 ? nil : UUID(), t = i % 7 == 6 ? 1 : 0
            let from = Rational(Int64.random(in: 0...5, using: &dice))
            var picture = Clip(mediaID: file, start: at, sourceStart: from, duration: length, linkID: link)
            if Int.random(in: 0..<3, using: &dice) == 0 { picture.transitionIn = Transition() }
            if Int.random(in: 0..<5, using: &dice) == 0 { picture.transitionOut = Transition(kind: .wipe, duration: Rational(1, 2)) }
            var sound = Clip(mediaID: file, start: at, sourceStart: from, duration: length, linkID: link)
            if Int.random(in: 0..<9, using: &dice) == 0 { sound.speed = Int.random(in: 0..<2, using: &dice) == 0 ? .zero : Rational(2) }
            if Int.random(in: 0..<9, using: &dice) == 0 { sound.isReversed = true }
            video[t].clips.append(picture)
            audio[t].clips.append(sound)
            at = at + length + (Int.random(in: 0..<5, using: &dice) == 0 ? Rational(2) : .zero)
        }
        var made = EditSequence(name: "Long", videoTracks: video, audioTracks: audio)
        made.softFade = Rational(1, 100)
        return made
    }

    static func linked(_ s: EditSequence, _ ids: Set<UUID>) -> Set<UUID> {
        let links = Set(ids.compactMap { s.clip($0)?.linkID })
        return links.isEmpty ? ids : ids.union(s.allClips.filter { $0.linkID.map(links.contains) ?? false }.map(\.id))
    }

    @Test(arguments: 1...12) func sameAnswers(seed: Int) {
        let s = Self.sequence(60, seed: UInt64(seed))
        var dice = Dice(state: UInt64(seed) &* 77)
        let all = s.allClips
        for size in [0, 1, 3, 20, all.count] {
            var ids = Set(all.shuffled(using: &dice).prefix(size).map(\.id))
            #expect(s.withLinked(ids) == Self.linked(s, ids))
            #expect(Set(s.clips(ids).map(\.id)) == ids && s.clips(ids).allSatisfy { s.clip($0.id) == $0 })
            #expect(s.clips(ids, .audio).allSatisfy { s.place(of: $0.id)?.kind == .audio })
            #expect(s.hasLinks(ids) == ids.contains { id in
                s.clip(id)?.linkID.map { link in all.contains { $0.id != id && $0.linkID == link } } ?? false
            })
            // A ripple delete takes them all, but for those on locked tracks.
            let locked = Set((s.videoTracks + s.audioTracks).filter(\.isLocked).flatMap(\.clips).map(\.id))
            var rippled = s
            rippled.rippleDelete(ids)
            #expect(Set(rippled.allClips.map(\.id)) == Set(all.map(\.id)).subtracting(Self.linked(s, ids).subtracting(locked)))
            // An id of nothing on the timeline stays, as it did.
            ids.insert(UUID())
            #expect(s.withLinked(ids) == Self.linked(s, ids))
        }
        #expect(s.duration == all.map(\.end).max())
        #expect(!s.isEmpty && EditSequence(name: "").isEmpty && EditSequence(name: "").duration == .zero)
    }

    @Test func eachFileIsAskedForOnce() {
        let s = Self.sequence(60, seed: 5)
        var asked: [UUID: Int] = [:]
        let lost = s.audioTracks[0].clips[0].mediaID
        let made = s.soundSources { asked[$0, default: 0] += 1; return $0 == lost ? nil : URL(filePath: "/\($0).wav") }
        #expect(asked.count == 4 && asked.values.allSatisfy { $0 == 1 })
        #expect(!made.isEmpty && !made.contains { $0.url.lastPathComponent == "\(lost).wav" })
    }

    /// THREAD_BENCH=1: how long each step takes with 6,000 linked pairs.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["THREAD_BENCH"] != nil)) func timings() {
        let s = Self.sequence(6000, seed: 1), clips = s.videoTracks[0].clips, one: Set = [clips[3000].id], every = Set(s.allClips.map(\.id))
        func time(_ name: String, _ work: () -> Void) {
            var took: [Double] = []
            for _ in 0..<15 {
                let from = ContinuousClock.now
                work()
                let d = (ContinuousClock.now - from).components
                took.append(Double(d.seconds) * 1000 + Double(d.attoseconds) / 1e15)
            }
            print("BENCH \(name): \(String(format: "%.2f", took.sorted()[7])) ms")
        }
        time("linked, one, plain") { _ = Self.linked(s, one) }
        time("linked, one") { _ = s.withLinked(one) }
        time("linked, every one") { _ = s.withLinked(every) }
        time("plain length") { _ = s.allClips.map(\.end).max() }
        time("length") { _ = s.duration }
        time("split") { var c = s; c.split(one, at: clips[3000].start + clips[3000].duration / Rational(2)) }
        time("remove") { var c = s; c.remove(one) }
        time("ripple delete") { var c = s; c.rippleDelete(one) }
        time("ripple delete every one") { var c = s; c.rippleDelete(every) }
        time("sound") { _ = s.soundSources { _ in URL(filePath: "/a.wav") } }
        time("transitions") { for t in s.videoTracks { _ = t.placedTransitions } }
        var other = s; other.markers = [Marker(time: .zero)]
        time("compare, same clips copied") { _ = s.videoTracks.map { $0.clips.map { $0 } } == s.videoTracks.map(\.clips) }
    }
}
