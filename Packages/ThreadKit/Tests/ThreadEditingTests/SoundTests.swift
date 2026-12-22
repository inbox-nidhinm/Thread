import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// A clip's volume: kept in files, through splits, and in bounds.
@Suite struct SoundTests {
    @Test func olderFilesReadAsFullVolume() throws {
        let clip = Clip(mediaID: UUID(), start: Rational(1), duration: Rational(2))
        let data = try JSONEncoder().encode(clip)
        #expect(!String(decoding: data, as: UTF8.self).contains("level"))
        #expect(try JSONDecoder().decode(Clip.self, from: data).volume == 1)
        var quiet = clip
        quiet.volume = 0.5
        #expect(try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(quiet)) == quiet)
    }

    @MainActor @Test func changesStayInBoundsAndSplitsKeepThem() {
        let clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(10))
        var project = Project()
        project.sequences[0].audioTracks = [Track(name: "A1", clips: [clip])]
        let store = ProjectStore(project: project)
        let id = project.sequences[0].id
        store.perform(.sequence(id, .setVolume([clip.id], 5)))
        #expect(store.project.sequences[0].clip(clip.id)?.volume == Clip.loudest)
        store.perform(.sequence(id, .setVolume([clip.id], -1)))
        var seq = store.project.sequences[0]
        #expect(seq.clip(clip.id)?.volume == 0)
        seq.split([clip.id], at: Rational(4))
        #expect(seq.audioTracks[0].clips.allSatisfy { $0.volume == 0 })
    }

    @MainActor @Test func aLiveChangeIsOneUndoStep() {
        let clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(10))
        var project = Project()
        project.sequences[0].audioTracks = [Track(name: "A1", clips: [clip])]
        let store = ProjectStore(project: project)
        let id = project.sequences[0].id
        for v in [0.9, 0.8, 0.7] { store.performLive([.sequence(id, .setVolume([clip.id], v))]) }
        store.endLive(actionName: "Change Volume")
        #expect(store.project.sequences[0].clip(clip.id)?.volume == 0.7)
        #expect(store.undoManager.undoActionName == "Change Volume")
        store.undoManager.undo()
        #expect(store.project.sequences[0].clip(clip.id)?.volume == 1)
    }
}
