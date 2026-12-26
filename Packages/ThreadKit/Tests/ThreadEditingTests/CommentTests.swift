import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Comments: added, edited, resolved and deleted by commands, each undone
/// like any change, and safe from an older Thread, which would drop them.
@MainActor @Suite struct CommentTests {
    typealias Comment = ThreadModel.Comment

    func store(_ project: Project = Project()) -> ProjectStore { ProjectStore(project: project) }
    func comments(_ store: ProjectStore) -> [Comment] { store.project.sequences[0].comments }

    @Test func aCommentIsAddedEditedAndDeletedWithUndo() throws {
        let store = store(), sequence = store.project.sequences[0].id
        let comment = Comment(text: "Slower here", time: Rational(3, 2), created: Date(timeIntervalSinceReferenceDate: 800_000_000.25),
                              point: .init(0.25, 0.5), stroke: [.init(0.25, 0.5), .init(0.4, 1.1)])
        store.perform(.sequence(sequence, .addComment(comment)))
        #expect(comments(store) == [comment])
        #expect(store.undoManager.undoActionName == "Add Comment")

        var resolved = comment
        resolved.isResolved = true
        resolved.text = "Slower here, by half"
        store.perform(.sequence(sequence, .updateComments([resolved])))
        #expect(store.undoManager.undoActionName == "Resolve Comment")
        #expect(comments(store) == [resolved])
        #expect(try ProjectFormat.decode(ProjectFormat.encode(store.project)) == store.project)

        store.perform(.sequence(sequence, .removeComments([comment.id])))
        #expect(comments(store).isEmpty)

        store.undoManager.undo()
        #expect(comments(store) == [resolved])
        store.undoManager.undo()
        #expect(comments(store) == [comment])
        store.undoManager.undo()
        #expect(comments(store).isEmpty)
    }

    @Test func aRepeatedMissingOrPlacelessCommentChangesNothing() {
        let store = store(), sequence = store.project.sequences[0].id
        let comment = Comment(text: "A", time: .zero, point: .init(0, 0))
        store.perform(.sequence(sequence, .addComment(comment)))
        let before = store.project
        store.perform(.sequence(sequence, .addComment(comment)))
        store.perform(.sequence(sequence, .updateComments([Comment(text: "B", time: .zero, point: .init(0, 0))])))
        store.perform(.sequence(sequence, .addComment(Comment(text: "C", time: .zero, point: .init(.nan, 0)))))
        store.perform(.sequence(sequence, .addComment(Comment(text: "D", time: Rational(-1), point: .init(0, 0)))))
        #expect(store.project == before)
    }

    /// Only a file with comments in it is one an older Thread refuses.
    @Test func onlyAFileWithCommentsNeedsThisThread() throws {
        let plain = try ProjectFormat.encode(Project())
        #expect(String(decoding: plain, as: UTF8.self).contains("\"formatVersion\":1"))
        var project = Project()
        project.sequences[0].addComment(Comment(text: "A", time: .zero, point: .init(0.5, 0.5)))
        #expect(String(decoding: try ProjectFormat.encode(project), as: UTF8.self).contains("\"formatVersion\":3"))
        #expect(!project.isBlank)
    }

    @Test func aFileFromBeforeCommentsOpensWithNone() throws {
        let text = String(decoding: try ProjectFormat.encode(Project()), as: UTF8.self)
        let old = text.replacing("\"comments\":[],", with: "")
        #expect(old != text)
        #expect(try ProjectFormat.decode(Data(old.utf8)).sequences[0].comments.isEmpty)
    }

    @Test func theFrameItIsAtFollowsTheRate() {
        let frame = FrameRate.film.frameDuration
        let comment = Comment(text: "A", time: Rational(45) * frame, point: .init(0, 0))
        #expect(comment.isAt(Rational(45) * frame, rate: .film))
        #expect(comment.isAt(Rational(45) * frame + frame / Rational(2), rate: .film))
        #expect(!comment.isAt(Rational(46) * frame, rate: .film))
        #expect(!comment.isAt(Rational(44) * frame, rate: .film))
    }

    /// Dragged out along the ruler: it shows on every frame it covers, the
    /// last one before its end, and only a file with one needs format 5.
    @Test func aCommentOverAStretchCoversItsFrames() throws {
        let frame = FrameRate.film.frameDuration
        let comment = Comment(text: "Too slow", time: Rational(48) * frame, duration: Rational(24) * frame, point: .init(0.5, 0.5))
        #expect(comment.end == Rational(72) * frame)
        for (at, shows) in [(47, false), (48, true), (60, true), (71, true), (72, false)] as [(Int64, Bool)] {
            #expect(comment.isAt(Rational(at) * frame, rate: .film) == shows, "frame \(at)")
        }
        var project = Project()
        project.sequences[0].addComment(comment)
        let data = try ProjectFormat.encode(project)
        #expect(String(decoding: data, as: UTF8.self).contains("\"formatVersion\":5"))
        #expect(try ProjectFormat.decode(data) == project)
        project.sequences[0].addComment(Comment(text: "Backwards", time: .zero, duration: Rational(-1), point: .init(0, 0)))
        #expect(project.sequences[0].comments == [comment])
    }

    @Test func theListIsNewestFirst() {
        var sequence = EditSequence(name: "S")
        sequence.addComment(Comment(text: "Old", time: .zero, created: Date(timeIntervalSince1970: 100), point: .init(0, 0)))
        sequence.addComment(Comment(text: "New", time: .zero, created: Date(timeIntervalSince1970: 200), point: .init(0, 0)))
        #expect(sequence.commentsNewestFirst.map(\.text) == ["New", "Old"])
    }

    /// As markers do: a comment stays at its moment whatever the clips do.
    @Test func aRippleLeavesCommentsAtTheirMoment() {
        var sequence = EditSequence(name: "S")
        let clips = (0..<2).map { Clip(mediaID: UUID(), start: Rational($0 * 2), duration: Rational(2)) }
        sequence.videoTracks[0].clips = clips
        sequence.addComment(Comment(text: "A", time: Rational(3), point: .init(0, 0)))
        sequence.rippleDelete([clips[0].id])
        #expect(sequence.comments.first?.time == Rational(3))
    }
}
