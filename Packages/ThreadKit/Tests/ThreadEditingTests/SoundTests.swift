import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// A clip's volume and pan: kept in files, through splits, and in bounds.
@Suite struct SoundTests {
    @Test func olderFilesReadAsUnchanged() throws {
        let clip = Clip(mediaID: UUID(), start: Rational(1), duration: Rational(2))
        let data = try JSONEncoder().encode(clip)
        #expect(!String(decoding: data, as: UTF8.self).contains("volume"))
        let back = try JSONDecoder().decode(Clip.self, from: data)
        #expect(back.volume == 0 && back.pan == 0)
        var loud = clip
        loud.volume = -6
        loud.pan = 0.5
        #expect(try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(loud)) == loud)
    }

    @Test func gainFollowsDecibels() {
        var clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(1))
        #expect(clip.gain == 1)
        clip.volume = -6
        #expect(abs(clip.gain - 0.501) < 0.001)
        clip.volume = Clip.silent
        #expect(clip.gain == 0)
    }

    @MainActor @Test func changesStayInBoundsAndSplitsKeepThem() {
        let clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(10))
        var project = Project()
        project.sequences[0].audioTracks = [Track(name: "A1", clips: [clip])]
        let store = ProjectStore(project: project)
        let id = project.sequences[0].id
        store.perform(.sequence(id, .setSound([clip.id], volume: 40, pan: nil)))
        store.perform(.sequence(id, .setSound([clip.id], volume: nil, pan: -3)))
        var seq = store.project.sequences[0]
        #expect(seq.clip(clip.id)?.volume == Clip.loudest)
        #expect(seq.clip(clip.id)?.pan == -1)
        seq.split([clip.id], at: Rational(4))
        #expect(seq.audioTracks[0].clips.allSatisfy { $0.volume == Clip.loudest && $0.pan == -1 })
    }

    @MainActor @Test func aLiveChangeIsOneUndoStep() {
        let clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(10))
        var project = Project()
        project.sequences[0].audioTracks = [Track(name: "A1", clips: [clip])]
        let store = ProjectStore(project: project)
        let id = project.sequences[0].id
        for v in [-1.0, -2, -3] { store.performLive([.sequence(id, .setSound([clip.id], volume: v, pan: nil))]) }
        store.endLive(actionName: "Change Volume")
        #expect(store.project.sequences[0].clip(clip.id)?.volume == -3)
        #expect(store.undoManager.undoActionName == "Change Volume")
        store.undoManager.undo()
        #expect(store.project.sequences[0].clip(clip.id)?.volume == 0)
    }
}
