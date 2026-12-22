import Foundation
import Testing
@testable import ThreadModel

struct GraphicsTrackTests {
    private func clip(_ media: UUID, _ start: Int64, _ length: Int64) -> Clip {
        Clip(mediaID: media, start: Rational(start), duration: Rational(length))
    }

    @Test func graphicsGoOnTheFirstFreeTrackAbove() {
        var s = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [clip(UUID(), 0, 4)]), Track(name: "V2", clips: [clip(UUID(), 3, 4)]), Track(name: "V3")])
        #expect(s.graphicsTrack(above: 0, from: Rational(0), to: Rational(4)) == 2)
        #expect(s.graphicsTrack(above: 0, from: Rational(0), to: Rational(3)) == 1)
        s.videoTracks[2].isLocked = true
        #expect(s.graphicsTrack(above: 0, from: Rational(0), to: Rational(4)) == 3)
        #expect(s.graphicsTrack(above: 2, from: Rational(0), to: Rational(4)) == 3)
    }

    @Test func aClipIsHiddenOnlyWhereItsGraphicsShowItsFootage() {
        let footage = UUID(), other = UUID(), title = UUID()
        let under = clip(footage, 0, 10), beside = clip(other, 10, 5)
        var s = EditSequence(name: "S", videoTracks: [Track(name: "V1", clips: [under, beside]),
                                                      Track(name: "V2", clips: [clip(title, 2, 4), clip(title, 6, 2), clip(title, 9, 4)])])
        #expect(s.hiddenUnderGraphics([title: []]).isEmpty)
        let hidden = s.hiddenUnderGraphics([title: [footage]])
        #expect(hidden == [under.id: [Rational(2)..<Rational(8), Rational(9)..<Rational(10)]])
        // Not by a track that is hidden, nor by one below.
        s.videoTracks[1].isHidden = true
        #expect(s.hiddenUnderGraphics([title: [footage]]).isEmpty)
        s.videoTracks[1].isHidden = false
        s.videoTracks.swapAt(0, 1)
        #expect(s.hiddenUnderGraphics([title: [footage]]).isEmpty)
    }
}
