import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// A clip's transform: kept in files, through splits and freeze frames, in
/// bounds, and undone as one step.
@Suite struct ClipTransformTests {
    func moved() -> ClipTransform {
        var t = ClipTransform()
        t.x = 120
        t.scale = 1.5
        t.rotation = -30
        t.opacity = 0.5
        t.cropLeft = 0.1
        t.setFlippedHorizontally(true)
        return t
    }

    @Test func filesKeepItAndOlderOnesReadWithout() throws {
        var clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(2))
        let plain = try JSONEncoder().encode(clip)
        #expect(!String(decoding: plain, as: UTF8.self).contains("transform"))
        #expect(try JSONDecoder().decode(Clip.self, from: plain).transform.isIdentity)
        clip.transform = moved()
        #expect(try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(clip)) == clip)
        #expect(clip.transform.cropRight == 0.1 && clip.transform.cropLeft == 0)
    }

    @MainActor @Test func changesAreHeldAndUndone() {
        let a = Clip(mediaID: UUID(), start: .zero, duration: Rational(10))
        var project = Project()
        project.sequences[0].videoTracks = [Track(name: "V1", clips: [a])]
        let store = ProjectStore(project: project)
        let id = project.sequences[0].id
        var wild = ClipTransform()
        wild.scale = 0
        wild.opacity = 3
        wild.x = .nan
        wild.cropTop = 0.7
        wild.cropBottom = 0.7
        store.perform(.sequence(id, .setTransforms([a.id: wild], name: "Change Scale")))
        let held = store.project.sequences[0].clip(a.id)!.transform
        #expect(held.scale == ClipTransform.scales.lowerBound && held.opacity == 1 && held.x == 0)
        #expect(held.cropTop == 0.7 && abs(held.cropBottom - 0.3) < 1e-9)
        #expect(store.undoManager.undoActionName == "Change Scale")
        store.undoManager.undo()
        #expect(store.project.sequences[0].clip(a.id)!.transform.isIdentity)
    }

    @Test func splitsAndFreezesKeepIt() {
        let a = Clip(mediaID: UUID(), start: .zero, duration: Rational(10), transform: moved())
        var s = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [a])])
        s.split([a.id], at: Rational(4))
        s.freezeFrame(a.id, at: Rational(2), rate: s.format.frameRate)
        #expect(s.videoTracks[0].clips.count == 4)
        #expect(s.videoTracks[0].clips.allSatisfy { $0.transform == moved() })
    }
}
