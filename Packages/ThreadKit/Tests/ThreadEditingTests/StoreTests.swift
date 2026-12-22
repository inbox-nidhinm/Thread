import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

@MainActor @Suite struct StoreTests {
    func asset(_ name: String) -> MediaAsset {
        MediaAsset(kind: .video, name: name, storage: .linked(LinkedFile(path: "/tmp/\(name)")), originalPath: "/tmp/\(name)",
                   fingerprint: MediaFingerprint(byteCount: Int64(name.count), sampleHash: name), info: MediaInfo())
    }

    @Test func importUndoesAndRedoes() {
        let store = ProjectStore(project: Project())
        store.undoManager.groupsByEvent = false
        store.undoManager.beginUndoGrouping()
        store.perform(.addMedia([asset("A.mov"), asset("B.mov")]))
        store.undoManager.endUndoGrouping()
        #expect(store.project.media.count == 2)
        #expect(store.undoManager.undoActionName == "Import 2 Files")
        store.undoManager.undo()
        #expect(store.project.media.isEmpty)
        store.undoManager.redo()
        #expect(store.project.media.map(\.name) == ["A.mov", "B.mov"])
    }

    @Test func removingMediaRemovesItsClips() {
        let a = asset("A.mov")
        var project = Project(media: [a])
        project.sequences[0].videoTracks[0].clips = [Clip(mediaID: a.id, start: .zero, duration: Rational(2))]
        let store = ProjectStore(project: project)
        store.perform(.removeMedia([a.id]))
        #expect(store.project.media.isEmpty)
        #expect(store.project.sequences[0].videoTracks[0].clips.isEmpty)
    }

    @Test func noChangeNoStep() {
        let store = ProjectStore(project: Project())
        var changes = 0
        store.didChange = { changes += 1 }
        store.perform(.setMediaFiles(.leaveInPlace))
        #expect(changes == 0)
        store.perform(.setMediaFiles(.copyIntoProject))
        #expect(changes == 1)
        #expect(store.project.settings.mediaFiles == .copyIntoProject)
    }

    @Test func updateReplacesInPlace() {
        var a = asset("A.mov")
        let store = ProjectStore(project: Project(media: [a, asset("B.mov")]))
        a.storage = .copied(relativePath: "Media/Video/A.mov")
        store.perform(.updateMedia([a]))
        #expect(store.project.media[0].storage == .copied(relativePath: "Media/Video/A.mov"))
        #expect(store.project.media.count == 2)
    }

    /// Steps made outside any event (as an import finishing in the
    /// background is) stay separate steps.
    @Test func stepsOutsideEventsStaySeparate() {
        let store = ProjectStore(project: Project())
        store.perform(.addMedia([asset("A")]))
        store.perform(.addMedia([asset("B")]))
        store.perform(.setMediaFiles(.copyIntoProject))
        store.undoManager.undo()
        #expect(store.project.media.count == 2)
        #expect(store.project.settings.mediaFiles == .leaveInPlace)
        store.undoManager.undo()
        #expect(store.project.media.count == 1)
        store.undoManager.redo()
        #expect(store.project.media.count == 2)
    }
}

@MainActor @Suite struct PreviewTests {
    @Test func nothingChangesWhileAVersionShows() {
        let base = Project()
        let store = ProjectStore(project: base)
        let version = Project(settings: ProjectSettings(mediaFiles: .copyIntoProject))
        store.preview = version
        #expect(store.shown == version)
        store.perform(.setMediaFiles(.copyIntoProject))
        store.performLive([.setMediaFiles(.copyIntoProject)])
        #expect(store.project == base)
        // Restoring is one step, and undoing it brings the project back.
        store.preview = nil
        store.perform(.restore(version))
        #expect(store.project == version)
        #expect(store.undoManager.undoActionName == "Restore Version")
        store.undoManager.undo()
        #expect(store.project == base)
    }
}
