import Foundation
import Testing
import ThreadModel
@testable import ThreadEditing

/// Which frame the home screen's picture of a project shows.
@MainActor @Suite struct ThumbnailTests {
    let media = UUID()

    func project(_ clips: [Clip], thumbnail: Rational? = nil) -> Project {
        var sequence = EditSequence(name: "S", format: SequenceFormat(width: 1920, height: 1080, frameRate: .fps25, dynamicRange: .sdr))
        sequence.videoTracks[0].clips = clips
        return Project(sequences: [sequence], thumbnailTime: thumbnail)
    }

    @Test func theFirstFrameWithAPictureUnlessOneIsChosen() {
        let clips = [Clip(mediaID: media, start: Rational(1), duration: Rational(4))]
        #expect(project([]).thumbnailMoment == nil)
        #expect(project(clips).thumbnailMoment == Rational(1))
        #expect(project(clips, thumbnail: Rational(3)).thumbnailMoment == Rational(3))
        // Cut shorter since: the last frame.
        #expect(project(clips, thumbnail: Rational(9)).thumbnailMoment == Rational(5) - FrameRate.fps25.frameDuration)
    }

    @Test func choosingUndoesAndIsKeptInTheFile() throws {
        let store = ProjectStore(project: project([Clip(mediaID: media, start: .zero, duration: Rational(4))]))
        let plain = try ProjectFormat.encode(store.project)
        #expect(!String(decoding: plain, as: UTF8.self).contains("thumbnailTime"))
        store.perform(.setThumbnailTime(Rational(2)))
        #expect(store.undoManager.undoActionName == "Thumbnail Frame")
        #expect(try ProjectFormat.decode(ProjectFormat.encode(store.project)).thumbnailTime == Rational(2))
        store.undoManager.undo()
        #expect(store.project.thumbnailTime == nil)
        #expect(try ProjectFormat.decode(plain) == store.project)
    }
}
