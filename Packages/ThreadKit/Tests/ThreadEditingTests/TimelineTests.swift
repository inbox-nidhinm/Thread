import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// The timeline's rules: overwrite, linked moves and trims, the blade,
/// detaching, and the holds that keep a sequence whole.
@MainActor @Suite struct TimelineTests {
    let rate = FrameRate.fps25
    func s(_ n: Int64) -> Rational { Rational(n) }

    func video(_ seconds: Int64 = 10, sound: Bool = true) -> MediaAsset {
        MediaAsset(kind: .video, name: "Clip.mov", storage: .linked(LinkedFile(path: "/tmp/Clip.mov")), originalPath: "/tmp/Clip.mov",
                   fingerprint: MediaFingerprint(byteCount: 1, sampleHash: UUID().uuidString),
                   info: MediaInfo(duration: Rational(seconds), pixelWidth: 1920, pixelHeight: 1080, frameRate: .film,
                                   colour: ColourInfo(transfer: "ITU_R_2100_HLG", bitDepth: 10), audioChannels: sound ? 2 : nil, sampleRate: sound ? 48000 : nil))
    }

    func store(with assets: [MediaAsset]) -> (ProjectStore, UUID) {
        let store = ProjectStore(project: Project())
        store.perform(.addMedia(assets))
        return (store, store.project.sequences[0].id)
    }

    func place(_ store: ProjectStore, _ seq: UUID, _ asset: MediaAsset, at t: Rational, v: Int = 0, a: Int = 0) -> [PlacedClip] {
        let clips = Placement.clips(for: asset, at: t, videoTrack: v, audioTrack: a, rate: rate)
        store.perform(.sequence(seq, .place(clips)))
        return clips
    }

    var sequence: (ProjectStore) -> EditSequence { { $0.project.sequences[0] } }

    @Test func aVideoWithSoundIsLinked() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: s(2))
        #expect(placed.count == 2)
        let sq = sequence(store)
        #expect(sq.videoTracks[0].clips.count == 1)
        #expect(sq.audioTracks[0].clips.count == 1)
        #expect(sq.videoTracks[0].clips[0].linkID != nil)
        #expect(sq.videoTracks[0].clips[0].linkID == sq.audioTracks[0].clips[0].linkID)
        #expect(sq.duration == s(12))
        #expect(store.undoManager.undoActionName == "Add Clip")
    }

    @Test func aSilentVideoHasNoSoundClip() {
        let asset = video(sound: false)
        let (store, seq) = store(with: [asset])
        #expect(place(store, seq, asset, at: .zero).count == 1)
        #expect(sequence(store).audioTracks[0].clips.isEmpty)
    }

    @Test func placingOverwrites() {
        let a = video(10), b = video(2)
        let (store, seq) = store(with: [a, b])
        _ = place(store, seq, a, at: .zero)
        _ = place(store, seq, b, at: s(4))
        let clips = sequence(store).videoTracks[0].clips
        #expect(clips.map(\.start) == [s(0), s(4), s(6)])
        #expect(clips.map(\.duration) == [s(4), s(2), s(4)])
        // The tail picks up where the cut left it in the file.
        #expect(clips[2].sourceStart == s(6))
        // Its second half no longer moves with the first half's sound.
        #expect(clips[2].linkID == nil)
    }

    @Test func movingTakesTheLinkedSound() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: s(2))
        store.perform(.sequence(seq, .move([placed[0].clip.id], by: s(3), videoTracks: 1, audioTracks: 0)))
        let sq = sequence(store)
        #expect(sq.videoTracks[0].clips.isEmpty)
        #expect(sq.videoTracks[1].clips.first?.start == s(5))
        #expect(sq.audioTracks[0].clips.first?.start == s(5))
    }

    @Test func movesAreHeldAtZeroAndToTheTracks() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: s(2))
        store.perform(.sequence(seq, .move([placed[0].clip.id], by: s(-9), videoTracks: 5, audioTracks: -3)))
        let sq = sequence(store)
        #expect(sq.videoTracks[1].clips.first?.start == .zero)
        #expect(sq.audioTracks[0].clips.first?.start == .zero)
    }

    @Test func detachedSoundMovesAlone() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: .zero)
        store.perform(.sequence(seq, .detach([placed[0].clip.id])))
        #expect(store.undoManager.undoActionName == "Detach Audio")
        #expect(!sequence(store).hasLinks([placed[0].clip.id]))
        store.perform(.sequence(seq, .move([placed[1].clip.id], by: s(1), videoTracks: 0, audioTracks: 1)))
        let sq = sequence(store)
        #expect(sq.videoTracks[0].clips.first?.start == .zero)
        #expect(sq.audioTracks[1].clips.first?.start == s(1))
        store.undoManager.undo()
        store.undoManager.undo()
        #expect(sequence(store).hasLinks([placed[0].clip.id]))
    }

    @Test func trimsAreHeldToTheFileAndNeighbours() {
        let a = video(10), b = video(10)
        let (store, seq) = store(with: [a, b])
        let first = place(store, seq, a, at: .zero)
        _ = place(store, seq, b, at: s(12))
        let id = first[0].clip.id
        // Past the file's end: held at 10.
        store.perform(.sequence(seq, .trim(id, .end, by: s(5), alone: false)))
        #expect(sequence(store).clip(id)?.duration == s(10))
        // Before the file's start: held.
        store.perform(.sequence(seq, .trim(id, .start, by: s(-3), alone: false)))
        #expect(sequence(store).clip(id)?.start == .zero)
        // In from the start: the sound follows.
        store.perform(.sequence(seq, .trim(id, .start, by: s(2), alone: false)))
        let sq = sequence(store)
        #expect(sq.clip(id)?.start == s(2))
        #expect(sq.clip(id)?.sourceStart == s(2))
        #expect(sq.audioTracks[0].clips[0].start == s(2))
        // Never shorter than a frame.
        store.perform(.sequence(seq, .trim(id, .end, by: s(-100), alone: false)))
        #expect(sequence(store).clip(id)?.duration == rate.frameDuration)
    }

    @Test func trimStopsAtTheNextClip() {
        let a = video(10), b = video(10)
        let (store, seq) = store(with: [a, b])
        let first = place(store, seq, a, at: .zero)
        _ = place(store, seq, b, at: s(12))
        store.perform(.sequence(seq, .trim(first[0].clip.id, .end, by: s(-5), alone: false)))
        store.perform(.sequence(seq, .trim(first[0].clip.id, .end, by: s(20), alone: false)))
        #expect(sequence(store).clip(first[0].clip.id)?.end == s(10))
    }

    @Test func theBladeCutsLinkedClipsTogether() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: .zero)
        store.perform(.sequence(seq, .split([placed[0].clip.id], at: s(4))))
        let sq = sequence(store)
        #expect(sq.videoTracks[0].clips.count == 2)
        #expect(sq.audioTracks[0].clips.count == 2)
        let (v2, a2) = (sq.videoTracks[0].clips[1], sq.audioTracks[0].clips[1])
        #expect(v2.sourceStart == s(4) && v2.duration == s(6))
        #expect(v2.linkID != nil && v2.linkID == a2.linkID)
        #expect(v2.linkID != sq.videoTracks[0].clips[0].linkID)
    }

    @Test func deletingTakesTheLinkedSound() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: .zero)
        store.perform(.sequence(seq, .remove([placed[0].clip.id])))
        #expect(sequence(store).isEmpty)
    }

    @Test func lockedTracksStayPut() {
        let asset = video()
        let (store, seq) = store(with: [asset])
        let placed = place(store, seq, asset, at: .zero)
        store.perform(.sequence(seq, .setTrack(.audio, 0, .locked, true)))
        store.perform(.sequence(seq, .move([placed[0].clip.id], by: s(2), videoTracks: 0, audioTracks: 0)))
        let sq = sequence(store)
        #expect(sq.videoTracks[0].clips.first?.start == s(2))
        #expect(sq.audioTracks[0].clips.first?.start == .zero)
    }

    @Test func allTracksCollapseInOneStep() {
        let (store, seq) = store(with: [])
        store.perform(.sequence(seq, .setTrack(.video, 1, .collapsed, true)))
        store.perform(.sequence(seq, .setAllCollapsed(true)))
        #expect((sequence(store).videoTracks + sequence(store).audioTracks).allSatisfy { $0.isCollapsed })
        #expect(store.undoManager.undoActionName == "Collapse All Tracks")
        store.undoManager.undo()
        #expect(sequence(store).videoTracks.map(\.isCollapsed) == [false, true])
        store.perform(.sequence(seq, .setAllCollapsed(false)))
        #expect((sequence(store).videoTracks + sequence(store).audioTracks).allSatisfy { !$0.isCollapsed })
    }

    @Test func settingsAreUndoStepsAndOlderFilesOpen() throws {
        let (store, seq) = store(with: [])
        store.perform(.changeSettings("Change Proxy Resolution") { $0.proxySize = .p540 })
        #expect(store.project.settings.proxySize == .p540)
        #expect(store.undoManager.undoActionName == "Change Proxy Resolution")
        store.perform(.sequence(seq, .chooseFormat(SequenceFormat(width: 1080, height: 1350))))
        store.perform(.sequence(seq, .setSoftFade(Rational(1, 50))))
        store.perform(.changeSettings("a") { $0.playbackRate = .fps24; $0.cacheLocation = .project; $0.mediaLocation = .folder(LinkedFile(path: "/a")) })
        #expect(sequence(store).keepsFormat && sequence(store).softFade == Rational(1, 50))
        #expect(try ProjectFormat.decode(ProjectFormat.encode(store.project)) == store.project)
        let old = try JSONDecoder().decode(ProjectSettings.self, from: Data(#"{"mediaFiles":"copyIntoProject"}"#.utf8))
        #expect(old == ProjectSettings(mediaFiles: .copyIntoProject))
        store.undoManager.undo()
        store.undoManager.undo()
        store.undoManager.undo()
        #expect(!sequence(store).keepsFormat && sequence(store).format == SequenceFormat())
    }

    @Test func formatComesFromTheFirstVideo() {
        let f = Placement.format(from: video(), keeping: SequenceFormat())
        #expect(f.width == 1920 && f.height == 1080 && f.frameRate == .film && f.dynamicRange == .hlg)
    }

    @Test func framesRound() {
        // 1.32 s is frame 33 at 25 fps; 1.3 s is half way through frame 32.
        #expect(Rational(132, 100).floored(to: .fps25) == Rational(132, 100))
        #expect(Rational(13, 10).floored(to: .fps25) == Rational(128, 100))
        #expect(Rational(133, 100).rounded(to: .fps25) == Rational(132, 100))
        #expect(Rational(-1, 100).floored(to: .fps25) == Rational(-1, 25))
    }
}
