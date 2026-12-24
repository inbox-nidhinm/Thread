import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Typing in the store: one undo step from the first letter to the last,
/// which gives way to anything else.
@MainActor @Suite struct TextEditingTests {
    let store: ProjectStore
    let clip = Clip(text: ClipText(words: "", fontSize: 72), start: .zero, duration: Rational(5))
    var id: UUID { store.project.sequences[0].id }
    var words: String? { store.project.sequences[0].clip(clip.id)?.text?.words }

    init() {
        let undo = UndoManager()
        undo.groupsByEvent = false
        store = ProjectStore(project: Project(), undoManager: undo)
    }

    func type(_ words: String) {
        var text = clip.text!
        text.words = words
        store.performLive([.sequence(id, .setTexts([clip.id: PlacedText(text, clip.transform)], name: "Type"))], named: "Add Text")
    }

    func add() { store.performLive([.sequence(id, .place([PlacedClip(clip: clip, kind: .video, track: 1)]))], named: "Add Text") }

    @Test func typingIsOneStep() {
        let before = store.project
        add()
        type("H")
        type("Hi")
        #expect(!store.isLive)
        store.endOpenLive()
        #expect(words == "Hi" && store.undoManager.undoActionName == "Add Text")
        store.undoManager.undo()
        #expect(store.project == before && !store.undoManager.canUndo)
    }

    @Test func aTextNeverTypedLeavesNoStep() {
        let before = store.project
        add()
        store.cancelLive()
        #expect(store.project == before && !store.undoManager.canUndo)
    }

    @Test func somethingElseHappeningEndsTheStep() {
        add()
        type("Hi")
        store.perform(.sequence(id, .addMarker(Marker(time: .zero))))
        type("Hi there")
        store.endOpenLive()
        store.undoManager.undo()
        #expect(words == "Hi" && store.project.sequences[0].markers.count == 1)
        store.undoManager.undo()
        #expect(words == "Hi" && store.project.sequences[0].markers.isEmpty)
        store.undoManager.undo()
        #expect(words == nil)
    }
}
